import Foundation

let appOwnerTests: [(String, () -> Void)] = [
    ("testOutermostDiaHelper", testOutermostDiaHelper),
    ("testOutermostDiscordInAppSupport", testOutermostDiscordInAppSupport),
    ("testNoApp", testNoApp),
    ("testBundleIDOfRealApp", testBundleIDOfRealApp),
    ("testOwnerFallback", testOwnerFallback),
]

func testOutermostDiaHelper() {
    let exe = "/Applications/Dia.app/Contents/Frameworks/ArcCore.framework/Helpers/Browser Helper (Aperitif).app/Contents/MacOS/Browser Helper (Aperitif)"
    check(AppOwner.outermostAppPath(exe) == "/Applications/Dia.app", "Dia helper belongs to Dia.app")
}

func testOutermostDiscordInAppSupport() {
    let exe = "/Users/x/Library/Application Support/discord/app-0.0.427/Discord.app/Contents/Frameworks/Discord Helper.app/Contents/MacOS/Discord Helper"
    check(AppOwner.outermostAppPath(exe) == "/Users/x/Library/Application Support/discord/app-0.0.427/Discord.app",
          "Discord helper belongs to the outer Discord.app")
}

func testNoApp() {
    check(AppOwner.outermostAppPath("/usr/bin/afplay") == nil, "a plain binary has no app")
    check(AppOwner.outermostAppPath("") == nil, "empty path has no app")
}

func testBundleIDOfRealApp() {
    check(AppOwner.bundleID(appPath: "/System/Applications/Calculator.app") == "com.apple.calculator",
          "reads the bundle ID from Info.plist")
}

func testOwnerFallback() {
    check(AppOwner.ownerBundleID(executablePath: "/usr/bin/afplay", fallback: "x") == "x",
          "falls back to the process's own bundle ID")
    check(AppOwner.ownerBundleID(executablePath: "/System/Applications/Calculator.app/Contents/MacOS/Calculator",
                                 fallback: "x") == "com.apple.calculator",
          "uses the owning app's bundle ID")
}
