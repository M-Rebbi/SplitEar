import Foundation

let pickerModelTests: [(String, () -> Void)] = [
    ("testExcludesAddedAndSelf", testExcludesAddedAndSelf),
    ("testPlayingFirstThenName", testPlayingFirstThenName),
    ("testQueryFilters", testQueryFilters),
    ("testSafariUnsupported", testSafariUnsupported),
    ("testDedupes", testDedupes),
    ("testChosenAppChecks", testChosenAppChecks),
    ("testSelectedAppsInListOrder", testSelectedAppsInListOrder),
]

private func app(_ id: String, _ name: String) -> RunningAppInfo {
    RunningAppInfo(bundleID: id, name: name, appPath: "/Applications/\(name).app")
}

private let selfID = "dev.splitear.SplitEar"

private func candidates(_ running: [RunningAppInfo], added: Set<String> = [], playing: Set<String> = [],
                        query: String = "") -> [PickerCandidate] {
    PickerModel.candidates(running: running, added: added, playing: playing,
                           ownBundleID: selfID, query: query)
}

func testExcludesAddedAndSelf() {
    let c = candidates([app("a", "A"), app("b", "B"), app(selfID, "SplitEar")], added: ["a"])
    check(c.map(\.id) == ["b"], "only b remains: \(c.map(\.id))")
}

func testPlayingFirstThenName() {
    let c = candidates([app("zoom", "zoom"), app("arc", "Arc"), app("spotify", "spotify")], playing: ["spotify"])
    check(c.map(\.id) == ["spotify", "arc", "zoom"], "playing first, then by name: \(c.map(\.id))")
    check(c.first?.isPlaying == true, "spotify is marked playing")
}

func testQueryFilters() {
    let c = candidates([app("zoom", "zoom"), app("spotify", "Spotify")], query: "SPO")
    check(c.map(\.id) == ["spotify"], "case-insensitive name filter: \(c.map(\.id))")
}

func testSafariUnsupported() {
    let c = candidates([app("com.apple.Safari", "Safari")])
    check(c.count == 1 && c[0].isSupported == false, "Safari is listed but unsupported: \(c)")
}

func testDedupes() {
    let c = candidates([app("a", "A"), app("a", "A")])
    check(c.count == 1, "one candidate per bundle ID: \(c.count)")
}

func testChosenAppChecks() {
    func v(_ id: String?) -> ChosenAppCheck {
        PickerModel.checkChosen(bundleID: id, added: ["a"], ownBundleID: selfID)
    }
    check(v("b") == .ok, "a new app is accepted")
    check(v(nil) == .noBundleID, "an app without a bundle ID is rejected")
    check(v("com.apple.Safari") == .unsupported, "Safari is rejected")
    check(v(selfID) == .isSplitEar, "SplitEar itself is rejected (it would mute its own output)")
    check(v("a") == .alreadyAdded, "an app already in the list is reported")
    check(ChosenAppCheck.isSplitEar.message != nil && ChosenAppCheck.ok.message == nil, "messages only for rejections")
}

func testSelectedAppsInListOrder() {
    let c = candidates([app("zoom", "Zoom"), app("arc", "Arc"), app("com.apple.Safari", "Safari")])
    let picked = PickerModel.selectedApps(c, selection: ["zoom", "arc", "com.apple.Safari", "gone"])
    check(picked.map(\.bundleID) == ["arc", "zoom"],
          "selected supported apps, in list order, unsupported and stale IDs dropped: \(picked.map(\.bundleID))")
}
