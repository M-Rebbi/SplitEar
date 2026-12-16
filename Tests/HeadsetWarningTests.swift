import Foundation

let headsetWarningTests: [(String, () -> Void)] = [
    ("testMonoHeadsetOffersBuiltInMic", testMonoHeadsetOffersBuiltInMic),
    ("testNoWarningWhenSplitWorks", testNoWarningWhenSplitWorks),
    ("testWaitsAfterSwitchingMic", testWaitsAfterSwitchingMic),
    ("testStillMonoAfterSwitchPointsToApp", testStillMonoAfterSwitchPointsToApp),
    ("testNoBuiltInMicPointsToApp", testNoBuiltInMicPointsToApp),
    ("testFailedSwitchPointsToApp", testFailedSwitchPointsToApp),
    ("testHeadsetMicChosenAgainOffersAgain", testHeadsetMicChosenAgainOffersAgain),
    ("testInstructionNamesTheApp", testInstructionNamesTheApp),
    ("testInstructionWithoutAppName", testInstructionWithoutAppName),
    ("testInstructionWhenDefaultIsHeadset", testInstructionWhenDefaultIsHeadset),
]

/// A headset in call mode, with its mic as the Mac's default input.
private let inCall = HeadsetState(outputIsBluetooth: true, outputChannels: 1, bluetoothMicInUse: true,
                                  defaultInputIsBluetooth: true, builtInMic: "Mac Mic")

private func warning(_ state: HeadsetState, since: TimeInterval? = nil, failed: Bool = false) -> HeadsetWarning {
    HeadsetWarning.current(state, secondsSinceSwitch: since, switchFailed: failed)
}

func testMonoHeadsetOffersBuiltInMic() {
    check(warning(inCall) == .offerMic("Mac Mic"), "got \(warning(inCall))")
}

func testNoWarningWhenSplitWorks() {
    var stereo = inCall; stereo.outputChannels = 2
    check(warning(stereo) == .none, "stereo headset")
    var wired = inCall; wired.outputIsBluetooth = false
    check(warning(wired) == .none, "mono output that isn't Bluetooth")
    var speaker = inCall; speaker.bluetoothMicInUse = false
    check(warning(speaker) == .none, "mono Bluetooth speaker, no mic in use")
}

func testWaitsAfterSwitchingMic() {
    var switched = inCall; switched.defaultInputIsBluetooth = false
    check(warning(switched, since: 1) == .switching, "got \(warning(switched, since: 1))")
}

func testStillMonoAfterSwitchPointsToApp() {
    var switched = inCall; switched.defaultInputIsBluetooth = false
    switched.micApp = "Discord"
    let expected = HeadsetWarning.chooseInApp(app: "Discord", useDefault: true)
    check(warning(switched, since: 6) == expected, "after the wait")
    check(warning(switched) == expected, "default was never the headset")
}

func testNoBuiltInMicPointsToApp() {
    var mini = inCall; mini.builtInMic = nil
    check(warning(mini) == .chooseInApp(app: nil, useDefault: false), "got \(warning(mini))")
}

func testFailedSwitchPointsToApp() {
    check(warning(inCall, failed: true) == .chooseInApp(app: nil, useDefault: false), "got \(warning(inCall, failed: true))")
}

func testHeadsetMicChosenAgainOffersAgain() {
    check(warning(inCall, since: 60) == .offerMic("Mac Mic"), "got \(warning(inCall, since: 60))")
}

func testInstructionNamesTheApp() {
    let text = HeadsetWarning.chooseInApp(app: "Discord", useDefault: true).appInstruction
    check(text == "Discord is set to use your headset mic. In Discord's settings, change the microphone to Default.",
          "got \(text ?? "nil")")
}

func testInstructionWithoutAppName() {
    let text = HeadsetWarning.chooseInApp(app: nil, useDefault: true).appInstruction
    check(text == "Choose another mic in your call app's settings.", "got \(text ?? "nil")")
}

func testInstructionWhenDefaultIsHeadset() {
    // "Default" would still be the headset mic, so don't suggest it.
    let text = HeadsetWarning.chooseInApp(app: "Discord", useDefault: false).appInstruction
    check(text == "Discord is using your headset mic. Choose another microphone in Discord's settings.",
          "got \(text ?? "nil")")
}
