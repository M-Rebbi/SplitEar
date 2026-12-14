import Foundation

/// A running app as the Add-app window sees it.
nonisolated struct RunningAppInfo: Equatable, Sendable {
    let bundleID: String
    let name: String
    let appPath: String
}

/// One row in the Add-app window.
nonisolated struct PickerCandidate: Equatable, Identifiable, Sendable {
    let app: RunningAppInfo
    let isPlaying: Bool
    let isSupported: Bool
    var id: String { app.bundleID }
}

/// Builds the Add-app window's list.
nonisolated enum PickerModel {
    /// Apps whose audio SplitEar can't attribute (Safari plays through a shared WebKit process).
    static let unsupportedBundleIDs: Set<String> = ["com.apple.Safari"]

    static func candidates(running: [RunningAppInfo], added: Set<String>, playing: Set<String>,
                           ownBundleID: String, query: String) -> [PickerCandidate] {
        var seen = Set<String>()
        let q = query.trimmingCharacters(in: .whitespaces)
        return running
            .filter { app in
                app.bundleID != ownBundleID
                    && !added.contains(app.bundleID)
                    && seen.insert(app.bundleID).inserted
                    && (q.isEmpty || app.name.localizedCaseInsensitiveContains(q))
            }
            .map { PickerCandidate(app: $0,
                                   isPlaying: playing.contains($0.bundleID),
                                   isSupported: !unsupportedBundleIDs.contains($0.bundleID)) }
            .sorted { lhs, rhs in
                if lhs.isPlaying != rhs.isPlaying { return lhs.isPlaying }
                return lhs.app.name.localizedCaseInsensitiveCompare(rhs.app.name) == .orderedAscending
            }
    }
}
