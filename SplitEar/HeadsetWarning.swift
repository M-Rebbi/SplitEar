import Foundation

/// What we know about the headphones and microphones right now.
nonisolated struct HeadsetState: Equatable, Sendable {
    var outputIsBluetooth = false
    var outputChannels = 2
    /// Some app is recording from a Bluetooth microphone.
    var bluetoothMicInUse = false
    /// The Mac's default input is a Bluetooth microphone.
    var defaultInputIsBluetooth = false
    /// Name of the Mac's own microphone, nil if it has none (e.g. Mac mini).
    var builtInMic: String?
    /// Name of the app recording from the Bluetooth microphone, nil if unknown.
    var micApp: String?
}

/// Using a Bluetooth headset's microphone makes macOS switch it to mono, so left and
/// right can't be split. This decides what to tell the user about it.
nonisolated enum HeadsetWarning: Equatable, Sendable {
    case none
    /// Changing the Mac's default input may fix it; offer this microphone.
    case offerMic(String)
    /// The default input was just changed; give the headset time to return to stereo.
    case switching
    /// Changing the default input can't help: the app picked the headset mic itself.
    /// `useDefault`: the Mac's default is another mic, so the app can be set to Default.
    case chooseInApp(app: String?, useDefault: Bool)

    static func current(_ state: HeadsetState, secondsSinceSwitch: TimeInterval?,
                        switchFailed: Bool) -> HeadsetWarning {
        guard state.outputIsBluetooth, state.outputChannels == 1, state.bluetoothMicInUse else { return .none }
        let chooseInApp = HeadsetWarning.chooseInApp(app: state.micApp,
                                                     useDefault: !state.defaultInputIsBluetooth)
        if switchFailed { return chooseInApp }
        if let secondsSinceSwitch, secondsSinceSwitch < 5 { return .switching }
        if state.defaultInputIsBluetooth, let mic = state.builtInMic { return .offerMic(mic) }
        return chooseInApp
    }

    /// What to do in the call app; nil for the other cases.
    var appInstruction: String? {
        guard case .chooseInApp(let app, let useDefault) = self else { return nil }
        guard let app else { return "Choose another mic in your call app's settings." }
        return useDefault
            ? "\(app) is set to use your headset mic. In \(app)'s settings, change the microphone to Default."
            : "\(app) is using your headset mic. Choose another microphone in \(app)'s settings."
    }
}
