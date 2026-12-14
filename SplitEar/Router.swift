import CoreAudio
import os
import Foundation
import Combine

@MainActor
final class Router: ObservableObject {
    // Bundle-ID prefixes. Helper processes (e.g. "com.google.Chrome.helper.Renderer")
    // are where the sound actually comes from, so we match by prefix.
    static let discordPrefixes = ["com.hnc.Discord"]
    static let browserPrefixes = [
        "com.google.Chrome", "com.apple.Safari", "com.apple.WebKit",
        "company.thebrowser", "com.brave.Browser", "org.mozilla.firefox",
        "com.microsoft.edgemac", "com.operasoftware",
    ]

    @Published var enabled = false {
        didSet { enabled ? restart(force: true) : stopAll() }
    }
    @Published var discordPan: Float = 1 { didSet { applyGains() } }   // right ear
    @Published var browserPan: Float = -1 { didSet { applyGains() } }  // left ear
    @Published var discordVolume: Float = 1 { didSet { applyGains() } }
    @Published var browserVolume: Float = 1 { didSet { applyGains() } }
    @Published private(set) var status = "Off" {
        didSet { Log.router.info("status: \(self.status, privacy: .public)") }
    }

    // Debug launch arguments (read from UserDefaults' argument domain), e.g.
    //   open SplitEar.app --args -SplitEarAutoEnable YES -SplitEarDebugProcess afplay
    // AutoEnable turns splitting on at launch; DebugProcess routes processes whose
    // executable name matches to the Browser (left) side, for testing without a browser.
    private let debugProcess = UserDefaults.standard.string(forKey: "SplitEarDebugProcess")
    private var statsTimer: Timer?

    private let discord = RouteEngine(name: "Discord")
    private let browser = RouteEngine(name: "Browser")
    /// All Core Audio setup/teardown runs here, never on the main thread: the first
    /// tap triggers the system permission prompt, which blocks the calling thread.
    /// Being serial also keeps start/stop/logStats calls on an engine in order.
    private let engineQueue = DispatchQueue(label: "SplitEar.engines", qos: .userInitiated)
    /// Bumped on every restart/stop so a late status update from an older run is ignored.
    private var generation = 0

    private var lastDiscord: [AudioObjectID] = []
    private var lastBrowser: [AudioObjectID] = []
    private var lastOutput = CA.unknown
    private var pending: Task<Void, Never>?

    init() {
        applyGains()
        listen(kAudioHardwarePropertyProcessObjectList)   // apps start/stop playing
        listen(kAudioHardwarePropertyDefaultOutputDevice) // headphones (dis)connected

        statsTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            // Scheduled on the main run loop, so we are already on the main actor.
            MainActor.assumeIsolated {
                guard let self else { return }
                let (d, b) = (self.discord, self.browser)
                self.engineQueue.async { d.logStats(); b.logStats() }
            }
        }
        Log.router.info("launched; debugProcess=\(self.debugProcess ?? "-", privacy: .public)")
        if UserDefaults.standard.bool(forKey: "SplitEarAutoEnable") {
            // didSet does not fire for assignments inside init, so defer it.
            Task { @MainActor in self.enabled = true }
        }
    }

    private func listen(_ selector: AudioObjectPropertySelector) {
        var addr = CA.address(selector)
        AudioObjectAddPropertyListenerBlock(CA.system, &addr, DispatchQueue.main) { [weak self] _, _ in
            Task { @MainActor in self?.scheduleRestart() }
        }
    }

    private func applyGains() {
        discord.set(pan: discordPan, volume: discordVolume)
        browser.set(pan: browserPan, volume: browserVolume)
    }

    private func scheduleRestart() {
        guard enabled else { return }
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            restart(force: false)
        }
    }

    private func matching(_ procs: [AudioProcess], _ prefixes: [String], debugName: String? = nil) -> [AudioObjectID] {
        procs.filter { p in
            prefixes.contains { p.bundleID.hasPrefix($0) } || (debugName != nil && p.executable == debugName)
        }
        .map(\.objectID)
        .sorted()
    }

    private func restart(force: Bool) {
        let output = CA.defaultOutputDevice()
        let procs = CA.audioProcesses()
        let d = matching(procs, Self.discordPrefixes)
        let b = matching(procs, Self.browserPrefixes, debugName: debugProcess)

        // Rebuild only the engine whose inputs changed, so e.g. a new browser
        // helper doesn't interrupt Discord. A new output device affects both.
        let outputChanged = output != lastOutput
        let restartDiscord = force || outputChanged || d != lastDiscord
        let restartBrowser = force || outputChanged || b != lastBrowser
        guard restartDiscord || restartBrowser else {
            Log.router.debug("restart skipped: nothing changed")
            return
        }
        Log.router.info("restart(force: \(force)) discord=\(restartDiscord) browser=\(restartBrowser) output=\(output) — \(procs.count) audio processes:")
        for p in procs {
            let side = d.contains(p.objectID) ? "DISCORD" : b.contains(p.objectID) ? "BROWSER" : "-"
            Log.router.info("  obj=\(p.objectID) pid=\(p.pid) runOut=\(p.isRunningOutput) \(side, privacy: .public) bundle=\(p.bundleID, privacy: .public) owner=\(p.ownerBundleID, privacy: .public) exe=\(p.executable, privacy: .public)")
        }
        lastDiscord = d; lastBrowser = b; lastOutput = output

        generation += 1
        let gen = generation
        if force { status = "Starting… (allow audio access if macOS asks)" }
        let (discord, browser) = (self.discord, self.browser)
        engineQueue.async {
            let discordError = restartDiscord ? Self.start(discord, d, output) : nil
            let browserError = restartBrowser ? Self.start(browser, b, output) : nil
            Task { @MainActor [weak self] in
                self?.finishRestart(gen: gen, discord: d.count, browser: b.count,
                                    discordError: discordError, browserError: browserError)
            }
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

    private func finishRestart(gen: Int, discord: Int, browser: Int,
                               discordError: String?, browserError: String?) {
        guard gen == generation, enabled else { return }   // superseded or switched off
        // Forget a failed side's process set so the next process-list change retries it.
        if discordError != nil { lastDiscord = [] }
        if browserError != nil { lastBrowser = [] }
        let errors = [discordError, browserError].compactMap { $0 }
        status = errors.isEmpty
            ? "On · Discord: \(discord) proc · Browser: \(browser) proc"
            : errors.joined(separator: "\n")
    }

    private func stopAll() {
        pending?.cancel()
        generation += 1
        let (discord, browser) = (self.discord, self.browser)
        engineQueue.async { discord.stop(); browser.stop() }
        lastDiscord = []; lastBrowser = []; lastOutput = CA.unknown
        status = "Off"
    }
}
