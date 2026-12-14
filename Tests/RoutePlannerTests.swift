import CoreAudio
import Foundation

let routePlannerTests: [(String, () -> Void)] = [
    ("testStartsActiveRoute", testStartsActiveRoute),
    ("testNeutralNotTapped", testNeutralNotTapped),
    ("testUnchangedSkips", testUnchangedSkips),
    ("testAppQuitStopsEngine", testAppQuitStopsEngine),
    ("testRelaunchRestartsWithNewIDs", testRelaunchRestartsWithNewIDs),
    ("testBecomingNeutralStops", testBecomingNeutralStops),
    ("testRemovedRouteStops", testRemovedRouteStops),
    ("testOutputChangeRestartsAll", testOutputChangeRestartsAll),
    ("testOnlyChangedRouteRestarts", testOnlyChangedRouteRestarts),
    ("testPlaying", testPlaying),
    ("testDebugRouteMatchesExecutable", testDebugRouteMatchesExecutable),
]

private func proc(_ id: AudioObjectID, owner: String, playing: Bool = true, exe: String = "x") -> AudioProcess {
    AudioProcess(objectID: id, pid: pid_t(id), bundleID: owner, isRunningOutput: playing,
                 executable: exe, executablePath: "", ownerBundleID: owner)
}

private let a = AppRoute(bundleID: "a", name: "A", appPath: "", pan: -1)
private let b = AppRoute(bundleID: "b", name: "B", appPath: "", pan: 1)

private func plan(_ routes: [AppRoute], _ procs: [AudioProcess],
                  running: [String: [AudioObjectID]] = [:],
                  output: AudioObjectID = 1, lastOutput: AudioObjectID = 1,
                  force: Bool = false) -> RoutePlan {
    RoutePlanner.plan(routes: routes, processes: procs, output: output,
                      running: running, lastOutput: lastOutput, force: force)
}

func testStartsActiveRoute() {
    let p = plan([a], [proc(11, owner: "a"), proc(10, owner: "a")])
    check(p.start == [EngineRequest(bundleID: "a", processes: [10, 11])], "starts a with sorted IDs: \(p.start)")
    check(p.stop == [], "nothing to stop")
}

func testNeutralNotTapped() {
    let neutral = AppRoute(bundleID: "a", name: "A", appPath: "")
    let p = plan([neutral], [proc(10, owner: "a")])
    check(p.start == [] && p.stop == [], "neutral app is never tapped: \(p)")
}

func testUnchangedSkips() {
    let p = plan([a], [proc(10, owner: "a")], running: ["a": [10]])
    check(p.start == [] && p.stop == [], "nothing changed: \(p)")
}

func testAppQuitStopsEngine() {
    let p = plan([a], [], running: ["a": [10]])
    check(p.stop == ["a"], "engine stops when the app's processes are gone: \(p)")
    check(p.start == [], "nothing to start")
}

func testRelaunchRestartsWithNewIDs() {
    let p = plan([a], [proc(20, owner: "a")], running: ["a": [10]])
    check(p.start == [EngineRequest(bundleID: "a", processes: [20])], "restarts with new IDs: \(p.start)")
}

func testBecomingNeutralStops() {
    let neutral = AppRoute(bundleID: "a", name: "A", appPath: "")
    let p = plan([neutral], [proc(10, owner: "a")], running: ["a": [10]])
    check(p.stop == ["a"] && p.start == [], "becoming neutral stops the engine: \(p)")
}

func testRemovedRouteStops() {
    let p = plan([b], [proc(10, owner: "a")], running: ["a": [10]])
    check(p.stop == ["a"], "removed route's engine stops: \(p)")
}

func testOutputChangeRestartsAll() {
    let p = plan([a, b], [proc(10, owner: "a"), proc(20, owner: "b")],
                 running: ["a": [10], "b": [20]], output: 2, lastOutput: 1)
    check(p.start.map(\.bundleID) == ["a", "b"], "new output restarts every engine: \(p.start)")
}

func testOnlyChangedRouteRestarts() {
    let p = plan([a, b], [proc(10, owner: "a"), proc(20, owner: "b"), proc(21, owner: "b")],
                 running: ["a": [10], "b": [20]])
    check(p.start == [EngineRequest(bundleID: "b", processes: [20, 21])], "only b restarts: \(p.start)")
}

func testPlaying() {
    let p = plan([a, b], [proc(10, owner: "a", playing: false), proc(11, owner: "b", playing: true)])
    check(p.playing == ["b"], "only b is playing: \(p.playing)")
}

func testDebugRouteMatchesExecutable() {
    let debug = AppRoute(bundleID: "debug.afplay", name: "afplay", appPath: "", pan: -1, matchExecutable: "afplay")
    let p = plan([debug], [proc(5, owner: "", exe: "afplay")])
    check(p.start == [EngineRequest(bundleID: "debug.afplay", processes: [5])], "matches by executable: \(p.start)")
}
