import Foundation

/// One app in the user's list, with where its audio should go.
nonisolated struct AppRoute: Codable, Identifiable, Equatable, Sendable {
    var bundleID: String
    var name: String
    /// Path of the .app bundle; used for the icon. Empty for debug routes.
    var appPath: String
    /// -1 = left ear only, 0 = both, +1 = right ear only.
    var pan: Float = 0
    /// 0 … 1.
    var volume: Float = 1
    /// Debug routes only: match processes by executable name instead of bundle ID.
    var matchExecutable: String? = nil

    var id: String { bundleID }

    /// Centre and full volume: the app is left alone and never tapped.
    var isNeutral: Bool { abs(pan) < 0.01 && volume > 0.99 }

    /// Where the app is now, for its icon; "" if it can't be found. Some apps move when
    /// they update (Discord's folder is named after its version), so if the saved path
    /// is gone, `lookup` finds the app by bundle ID.
    func currentPath(lookup: (String) -> String?) -> String {
        FileManager.default.fileExists(atPath: appPath) ? appPath : lookup(bundleID) ?? ""
    }

    /// Sliders rarely land exactly on centre / full volume, so values close to
    /// them snap there. That way dragging "back to the middle" really leaves the
    /// app untouched (neutral, not tapped).
    func snapped() -> AppRoute {
        var r = self
        if abs(r.pan) < 0.05 { r.pan = 0 }
        if r.volume > 0.97 { r.volume = 1 }
        return r
    }
}

/// Saves the route list and the master switch in UserDefaults.
nonisolated struct RouteStore {
    private let defaults: UserDefaults
    private static let routesKey = "routes"
    private static let enabledKey = "splitEnabled"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The saved routes, or an empty list if nothing (readable) is saved.
    func load() -> [AppRoute] {
        guard let data = defaults.data(forKey: Self.routesKey),
              let routes = try? JSONDecoder().decode([AppRoute].self, from: data)
        else { return [] }
        return routes
    }

    /// Saves the routes, leaving out temporary debug routes.
    func save(_ routes: [AppRoute]) {
        let persistent = routes.filter { $0.matchExecutable == nil }
        if let data = try? JSONEncoder().encode(persistent) {
            defaults.set(data, forKey: Self.routesKey)
        }
    }

    var splitEnabled: Bool {
        get { defaults.bool(forKey: Self.enabledKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.enabledKey) }
    }
}
