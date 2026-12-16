import AppKit
import CoreAudio
import os
import Foundation
import Combine

/// Keeps one RouteEngine running for every app in the user's list that isn't
/// neutral and is producing audio. The decisions come from `RoutePlanner`;
/// this class applies them and owns the engines.
@MainActor
final class Router: ObservableObject {
    @Published var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            store.splitEnabled = enabled
            enabled ? refresh(force: true) : stopAll()
        }
    }
    /// The user's list. The UI binds to `$router.routes[i].pan` / `.volume`.
    @Published var routes: [AppRoute] = [] {
        didSet { routesChanged(from: oldValue) }
    }
    /// Bundle IDs of routes whose app is currently playing sound.
    @Published private(set) var playing: Set<String> = []
    @Published private(set) var status = "Off" {
        didSet {
            if status != oldValue { Log.router.info("status: \(self.status, privacy: .public)") }
        }
    }
    /// Set while a Bluetooth headset is mono because its microphone is in use.
    @Published private(set) var headsetWarning = HeadsetWarning.none {
        didSet {
            if headsetWarning != oldValue {
                Log.router.info("headset warning: \(String(describing: self.headsetWarning), privacy: .public)")
            }
        }
    }

    private let store: RouteStore
    /// All Core Audio setup/teardown runs here, never on the main thread: the first
    /// tap triggers the system permission prompt, which blocks the calling thread.
    /// Being serial also keeps start/stop/logStats calls on an engine in order.
    private let engineQueue = DispatchQueue(label: "SplitEar.engines", qos: .userInitiated)
    private var engines: [String: RouteEngine] = [:]
    /// Process IDs each engine was last started with, by bundle ID.
    private var running: [String: [AudioObjectID]] = [:]
    private var lastOutput = CA.unknown
    /// Bumped on every refresh/stop so a late result from an older run is ignored.
    private var generation = 0
    private var startErrors = StartErrors()
    /// True from switching on until the first engine start finishes (it may wait on
    /// the permission prompt).
    private var isStarting = false
    private var pendingRefresh: Task<Void, Never>?
    private var pendingSave: Task<Void, Never>?
    private var statsTimer: Timer?
    private var micSwitchedAt: Date?
    private var micSwitchFailed = false

    init(store: RouteStore = RouteStore()) {
        self.store = store
        var routes = store.load()
        // Debug launch arguments, e.g.
        //   open SplitEar.app --args -SplitEarAutoEnable YES -SplitEarDebugProcess afplay
        // DebugProcess adds a temporary, unsaved route that taps processes with that
        // executable name and sends them to the left ear (for testing without real apps).
        let debugProcess = UserDefaults.standard.string(forKey: "SplitEarDebugProcess")
        if let exe = debugProcess {
            routes.append(AppRoute(bundleID: "debug.\(exe)", name: exe, appPath: "",
                                   pan: -1, volume: 1, matchExecutable: exe))
        }
        // Set the wrapper directly: assigning to a @Published property runs its didSet
        // even in init, which would re-save the list on every launch.
        _routes = Published(initialValue: routes)
        listen(kAudioHardwarePropertyProcessObjectList)   // apps start/stop audio
        listen(kAudioHardwarePropertyDefaultOutputDevice) // headphones (dis)connected

        // Quitting would otherwise drop a change still waiting in `scheduleSave`.
        // queue: nil runs the block right away on the posting (main) thread.
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.savePendingChanges() }
        }

        statsTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            // Scheduled on the main run loop, so we are already on the main actor.
            MainActor.assumeIsolated { self?.tick() }
        }
        Log.router.info("launched; \(routes.count) routes; debugProcess=\(debugProcess ?? "-", privacy: .public)")
        if store.splitEnabled || UserDefaults.standard.bool(forKey: "SplitEarAutoEnable") {
            // Deferred so init returns before any audio work starts.
            Task { @MainActor in self.enabled = true }
        }
        updatePlaying()
    }

    // MARK: - List editing

    func add(bundleID: String, name: String, appPath: String) {
        guard !routes.contains(where: { $0.bundleID == bundleID }) else { return }
        routes.append(AppRoute(bundleID: bundleID, name: name, appPath: appPath))
    }

    func remove(bundleID: String) {
        routes.removeAll { $0.bundleID == bundleID }
    }

    private func routesChanged(from old: [AppRoute]) {
        let snapped = routes.map { $0.snapped() }
        if snapped != routes {
            routes = snapped   // re-enters didSet once with the snapped values
            return
        }
        for route in routes {
            engines[route.bundleID]?.set(pan: route.pan, volume: route.volume)
        }
        scheduleSave()
        // A slider move only needs new gains, unless it crossed neutral (tap or untap).
        let activeBefore = Set(old.filter { !$0.isNeutral }.map(\.bundleID))
        let activeNow = Set(routes.filter { !$0.isNeutral }.map(\.bundleID))
        if activeBefore != activeNow || old.map(\.bundleID) != routes.map(\.bundleID) {
            updatePlaying()
            scheduleRefresh()
        }
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            savePendingChanges()
        }
    }

    /// Writes the routes now if a delayed save is waiting. Does nothing otherwise, so
    /// quitting without changes never overwrites a saved list that couldn't be read.
    private func savePendingChanges() {
        guard let pending = pendingSave else { return }
        pending.cancel()
        pendingSave = nil
        store.save(routes)
    }

    // MARK: - Engines

    private func listen(_ selector: AudioObjectPropertySelector) {
        var addr = CA.address(selector)
        AudioObjectAddPropertyListenerBlock(CA.system, &addr, DispatchQueue.main) { [weak self] _, _ in
            Task { @MainActor in self?.scheduleRefresh() }
        }
    }

    private func scheduleRefresh() {
        guard enabled else { return }
        pendingRefresh?.cancel()
        pendingRefresh = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            refresh(force: false)
        }
    }

    private func refresh(force: Bool) {
        guard enabled else { return }
        let output = CA.defaultOutputDevice()
        let procs = CA.audioProcesses()
        let plan = RoutePlanner.plan(routes: routes, processes: procs, output: output,
                                     running: running, lastOutput: lastOutput, force: force)
        playing = plan.playing
        lastOutput = output
        startErrors.prune(for: plan)
        guard !plan.start.isEmpty || !plan.stop.isEmpty else {
            Log.router.debug("refresh: nothing to change")
            updateStatus()
            return
        }
        Log.router.info("refresh(force: \(force)) output=\(output) start=\(plan.start.map(\.bundleID), privacy: .public) stop=\(plan.stop, privacy: .public)")
        let routed = Set(plan.start.flatMap(\.processes))
        for p in procs where routed.contains(p.objectID) {
            Log.router.info("  obj=\(p.objectID) pid=\(p.pid) runOut=\(p.isRunningOutput) owner=\(p.ownerBundleID, privacy: .public) exe=\(p.executable, privacy: .public)")
        }

        var toStop: [RouteEngine] = []
        for id in plan.stop {
            if let engine = engines.removeValue(forKey: id) { toStop.append(engine) }
            running[id] = nil
        }
        var toStart: [(RouteEngine, EngineRequest)] = []
        for request in plan.start {
            guard let route = routes.first(where: { $0.bundleID == request.bundleID }) else { continue }
            let engine = engines[request.bundleID] ?? RouteEngine(name: route.name)
            engines[request.bundleID] = engine
            engine.set(pan: route.pan, volume: route.volume)
            running[request.bundleID] = request.processes
            toStart.append((engine, request))
        }

        generation += 1
        let gen = generation
        if force { isStarting = true; updateStatus() }
        engineQueue.async {
            for engine in toStop { engine.stop() }
            let results = toStart.map { engine, request in
                (request, Self.start(engine, request.processes, output))
            }
            Task { @MainActor [weak self] in self?.finishRefresh(gen: gen, results: results) }
        }
    }

    /// Runs on `engineQueue`. Returns an error message, or nil on success.
    private nonisolated static func start(_ engine: RouteEngine, _ processes: [AudioObjectID],
                                          _ output: AudioObjectID) -> String? {
        do {
            try engine.start(processes: processes, output: output)
            return nil
        } catch {
            Log.router.error("engine start failed: \(error.localizedDescription, privacy: .public)")
            engine.stop()
            return error.localizedDescription
        }
    }

    private func finishRefresh(gen: Int, results: [(EngineRequest, String?)]) {
        // Skip results a newer refresh already replaced.
        for (request, error) in results where running[request.bundleID] == request.processes {
            startErrors.record(error, for: request.bundleID)
            // A failed engine isn't running: forget its process set so the next
            // change retries it.
            if error != nil { running[request.bundleID] = nil }
        }
        guard gen == generation, enabled else { return }   // superseded or switched off
        isStarting = false
        updateStatus()
    }

    private func stopAll() {
        pendingRefresh?.cancel()
        generation += 1
        let all = Array(engines.values)
        engines = [:]
        running = [:]
        lastOutput = CA.unknown
        startErrors = StartErrors()
        isStarting = false
        engineQueue.async { all.forEach { $0.stop() } }
        updateStatus()
        updateHeadsetWarning()
    }

    // MARK: - Headset microphone

    /// Makes the Mac's own microphone the default input, so a Bluetooth headset can
    /// go back to stereo. Apps set to a specific microphone ignore this.
    func useBuiltInMic() {
        do {
            guard let mic = CA.builtInMic() else { throw CAError(status: -1, what: "Find built-in microphone") }
            try CA.setDefaultInput(mic)
            micSwitchedAt = Date()
        } catch {
            Log.router.error("mic switch failed: \(error.localizedDescription, privacy: .public)")
            micSwitchFailed = true
        }
        updateHeadsetWarning()
    }

    /// Runs every second: the headset keeps its device ID when it changes between
    /// stereo and mono, so the default-output listener doesn't fire.
    private func updateHeadsetWarning() {
        var warning = HeadsetWarning.none
        if enabled, routes.contains(where: { !$0.isNeutral }) {
            warning = .current(CA.headsetState(output: CA.defaultOutputDevice()),
                               secondsSinceSwitch: micSwitchedAt.map { Date().timeIntervalSince($0) },
                               switchFailed: micSwitchFailed)
        }
        if warning == .none {
            micSwitchedAt = nil
            micSwitchFailed = false
        }
        if warning != headsetWarning { headsetWarning = warning }
    }

    // MARK: - Status

    private func tick() {
        let all = Array(engines.values)
        engineQueue.async { all.forEach { $0.logStats() } }
        updatePlaying()
        updateHeadsetWarning()
    }

    private func updatePlaying() {
        let plan = RoutePlanner.plan(routes: routes, processes: CA.audioProcesses(), output: lastOutput,
                                     running: running, lastOutput: lastOutput, force: false)
        if plan.playing != playing { playing = plan.playing }
        updateStatus()
    }

    private func updateStatus() {
        if !enabled {
            status = "Off"
        } else if isStarting {
            status = "Starting… (allow audio access if macOS asks)"
        } else if let message = startErrors.message {
            status = message
        } else {
            status = "On · \(playing.count) of \(routes.count) apps playing"
        }
    }
}
