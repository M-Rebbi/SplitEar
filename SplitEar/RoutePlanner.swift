import CoreAudio

/// One engine to (re)start: an app and the audio processes to tap for it.
nonisolated struct EngineRequest: Equatable, Sendable {
    let bundleID: String
    let processes: [AudioObjectID]   // sorted ascending
}

/// What the router should do after the process list or settings changed.
nonisolated struct RoutePlan: Equatable, Sendable {
    var start: [EngineRequest] = []  // (re)start these, in route order
    var stop: [String] = []          // bundle IDs, sorted
    var playing: Set<String> = []    // routes with at least one process playing sound
}

/// Pure decision logic: which app engines should run, given the current state.
nonisolated enum RoutePlanner {
    static func processes(for route: AppRoute, in processes: [AudioProcess]) -> [AudioObjectID] {
        processes.filter { p in
            if let exe = route.matchExecutable { return p.executable == exe }
            return p.ownerBundleID == route.bundleID
        }
        .map(\.objectID)
        .sorted()
    }

    /// - Parameters:
    ///   - running: process IDs each running engine was started with, by bundle ID.
    ///   - force: restart every active engine (e.g. splitting was just switched on).
    static func plan(routes: [AppRoute], processes: [AudioProcess], output: AudioObjectID,
                     running: [String: [AudioObjectID]], lastOutput: AudioObjectID,
                     force: Bool) -> RoutePlan {
        var plan = RoutePlan()
        var active = Set<String>()
        let outputChanged = output != lastOutput

        for route in routes {
            let matched = Self.processes(for: route, in: processes)
            if processes.contains(where: { matched.contains($0.objectID) && $0.isRunningOutput }) {
                plan.playing.insert(route.bundleID)
            }
            guard !route.isNeutral else { continue }
            active.insert(route.bundleID)

            if matched.isEmpty {
                if running[route.bundleID] != nil { plan.stop.append(route.bundleID) }
            } else if force || outputChanged || running[route.bundleID] != matched {
                plan.start.append(EngineRequest(bundleID: route.bundleID, processes: matched))
            }
        }

        // Engines for routes that were removed or became neutral.
        plan.stop += running.keys.filter { !active.contains($0) }
        plan.stop.sort()
        return plan
    }
}
