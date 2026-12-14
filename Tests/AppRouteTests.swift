import Foundation

let appRouteTests: [(String, () -> Void)] = [
    ("testNeutral", testNeutral),
    ("testRoundTrip", testRoundTrip),
    ("testDebugRouteNotSaved", testDebugRouteNotSaved),
    ("testCorruptDataLoadsEmpty", testCorruptDataLoadsEmpty),
    ("testSplitEnabledPersists", testSplitEnabledPersists),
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
