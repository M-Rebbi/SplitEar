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

    private let store = RouteStore()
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
    private var lastError: String?
    /// True from switching on until the first engine start finishes (it may wait on
    /// the permission prompt).
    private var isStarting = false
    private var pendingRefresh: Task<Void, Never>?
    private var pendingSave: Task<Void, Never>?
    private var statsTimer: Timer?

    init() {
        routes = store.load()   // didSet doesn't run in init, so this doesn't re-save
        // Debug launch arguments, e.g.
        //   open SplitEar.app --args -SplitEarAutoEnable YES -SplitEarDebugProcess afplay
        // DebugProcess adds a temporary, unsaved route that taps processes with that
        // executable name and sends them to the left ear (for testing without real apps).
        let debugProcess = UserDefaults.standard.string(forKey: "SplitEarDebugProcess")
        if let exe = debugProcess {
            routes.append(AppRoute(bundleID: "debug.\(exe)", name: exe, appPath: "",
                                   pan: -1, volume: 1, matchExecutable: exe))
        }
        listen(kAudioHardwarePropertyProcessObjectList)   // apps start/stop audio
        listen(kAudioHardwarePropertyDefaultOutputDevice) // headphones (dis)connected

        statsTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            // Scheduled on the main run loop, so we are already on the main actor.
            MainActor.assumeIsolated { self?.tick() }
        }
        Log.router.info("launched; \(self.routes.count) routes; debugProcess=\(debugProcess ?? "-", privacy: .public)")
        if store.splitEnabled || UserDefaults.standard.bool(forKey: "SplitEarAutoEnable") {
            // didSet does not fire for assignments inside init, so defer it.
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
            store.save(routes)
        }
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
            var failures: [(EngineRequest, String)] = []
            for (engine, request) in toStart {
                if let error = Self.start(engine, request.processes, output) {
                    failures.append((request, error))
                }
            }
            let result = failures
            Task { @MainActor [weak self] in self?.finishRefresh(gen: gen, failures: result) }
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

    private func finishRefresh(gen: Int, failures: [(EngineRequest, String)]) {
        // A failed engine isn't running: forget its process set (unless a newer refresh
        // already replaced it) so the next change retries it.
        for (request, _) in failures where running[request.bundleID] == request.processes {
            running[request.bundleID] = nil
        }
        guard gen == generation, enabled else { return }   // superseded or switched off
        isStarting = false
        lastError = failures.isEmpty ? nil : failures.map(\.1).joined(separator: "\n")
        updateStatus()
    }

    private func stopAll() {
        pendingRefresh?.cancel()
        generation += 1
        let all = Array(engines.values)
        engines = [:]
        running = [:]
        lastOutput = CA.unknown
        lastError = nil
        isStarting = false
        engineQueue.async { all.forEach { $0.stop() } }
        updateStatus()
    }

    // MARK: - Status

    private func tick() {
        let all = Array(engines.values)
        engineQueue.async { all.forEach { $0.logStats() } }
        updatePlaying()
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
        } else if let lastError {
            status = lastError
        } else {
            status = "On · \(playing.count) of \(routes.count) apps playing"
        }
    }
}
