import Foundation

let appRouteTests: [(String, () -> Void)] = [
    ("testNeutral", testNeutral),
    ("testRoundTrip", testRoundTrip),
    ("testDebugRouteNotSaved", testDebugRouteNotSaved),
    ("testCorruptDataLoadsEmpty", testCorruptDataLoadsEmpty),
    ("testSplitEnabledPersists", testSplitEnabledPersists),
    ("testSnapsNearCentre", testSnapsNearCentre),
    ("testPathKeptWhileAppIsThere", testPathKeptWhileAppIsThere),
    ("testMovedAppIsLookedUp", testMovedAppIsLookedUp),
    ("testMissingAppHasNoPath", testMissingAppHasNoPath),
]

private func freshDefaults() -> UserDefaults {
    UserDefaults(suiteName: "splitear.tests.\(UUID().uuidString)")!
}

private func route(_ id: String, pan: Float = 0, volume: Float = 1) -> AppRoute {
    AppRoute(bundleID: id, name: id, appPath: "/Applications/\(id).app", pan: pan, volume: volume)
}

func testNeutral() {
    check(route("a").isNeutral, "centre + full volume is neutral")
    check(!route("a", pan: 0.5).isNeutral, "panned is not neutral")
    check(!route("a", volume: 0.5).isNeutral, "quieter is not neutral")
    check(route("a", pan: 0.005).isNeutral, "tiny pan counts as centre")
}

func testRoundTrip() {
    let d = freshDefaults()
    let routes = [route("a", pan: -1), route("b", volume: 0.3)]
    RouteStore(defaults: d).save(routes)
    check(RouteStore(defaults: d).load() == routes, "load returns saved routes in order")
}

func testDebugRouteNotSaved() {
    let d = freshDefaults()
    var debug = route("debug.afplay", pan: -1)
    debug.matchExecutable = "afplay"
    let normal = route("a", pan: 1)
    RouteStore(defaults: d).save([normal, debug])
    check(RouteStore(defaults: d).load() == [normal], "debug route is not persisted")
}

func testCorruptDataLoadsEmpty() {
    let d = freshDefaults()
    d.set(Data("nope".utf8), forKey: "routes")
    check(RouteStore(defaults: d).load() == [], "corrupt data loads as empty list")
}

func testSplitEnabledPersists() {
    let d = freshDefaults()
    RouteStore(defaults: d).splitEnabled = true
    check(RouteStore(defaults: d).splitEnabled, "splitEnabled persists")
}

func testSnapsNearCentre() {
    // Dragging back to the middle rarely lands on exactly 0 / 1; near enough must count.
    let near = route("a", pan: 0.04, volume: 0.98).snapped()
    check(near.pan == 0 && near.volume == 1, "near-centre snaps to neutral: \(near)")
    check(near.isNeutral, "snapped route is neutral (untapped)")
    let away = route("a", pan: 0.06, volume: 0.9).snapped()
    check(away.pan == 0.06 && away.volume == 0.9, "values outside the snap zone are kept: \(away)")
}

func testPathKeptWhileAppIsThere() {
    let here = AppRoute(bundleID: "a", name: "A", appPath: NSTemporaryDirectory())
    let path = here.currentPath { _ in "/other/A.app" }
    check(path == NSTemporaryDirectory(), "got \(path)")
}

func testMovedAppIsLookedUp() {
    let moved = AppRoute(bundleID: "a", name: "A", appPath: "/no/such/app-1/A.app")
    let path = moved.currentPath { $0 == "a" ? "/app-2/A.app" : nil }
    check(path == "/app-2/A.app", "got \(path)")
}

func testMissingAppHasNoPath() {
    let gone = AppRoute(bundleID: "a", name: "A", appPath: "/no/such/A.app")
    let path = gone.currentPath { _ in nil }
    check(path.isEmpty, "got \(path)")
}
