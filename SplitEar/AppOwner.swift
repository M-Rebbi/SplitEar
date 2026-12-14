import Foundation

/// Works out which app a process belongs to.
///
/// An app's sound often comes from a helper process (e.g. Dia's
/// "Browser Helper (Aperitif)") whose bundle ID differs from the app's. Helpers
/// always live inside their app's bundle, so the owner is the outermost `.app`
/// in the executable's path.
nonisolated enum AppOwner {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: String?] = [:]

    /// "/Applications/Dia.app/…/Helper.app/Contents/MacOS/Helper" → "/Applications/Dia.app".
    static func outermostAppPath(_ executablePath: String) -> String? {
        var path = ""
        for component in executablePath.split(separator: "/", omittingEmptySubsequences: true) {
            path += "/" + component
            if component.hasSuffix(".app") { return path }
        }
        return nil
    }

    /// The bundle ID in an app's Info.plist (cached per path).
    static func bundleID(appPath: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        if let cached = cache[appPath] { return cached }
        let id = Bundle(path: appPath)?.bundleIdentifier
        cache[appPath] = id
        return id
    }

    /// The owning app's bundle ID, or `fallback` (the process's own ID) if it isn't inside an app.
    static func ownerBundleID(executablePath: String, fallback: String) -> String {
        guard let app = outermostAppPath(executablePath), let id = bundleID(appPath: app) else {
            return fallback
        }
        return id
    }
}
