import CoreAudio
import Foundation

struct CAError: LocalizedError {
    let status: OSStatus
    let what: String
    var errorDescription: String? { "\(what) failed (OSStatus \(status))" }
}

nonisolated struct AudioProcess: Sendable {
    let objectID: AudioObjectID
    let pid: pid_t
    let bundleID: String
    let isRunningOutput: Bool
    /// Executable file name, e.g. "afplay". Used for debug matching.
    let executable: String
    /// Full executable path, "" if unknown.
    let executablePath: String
    /// Bundle ID of the app this process belongs to (helpers map to their app).
    let ownerBundleID: String
}

/// Thin helpers around the Core Audio C API.
nonisolated enum CA {
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static let unknown = AudioObjectID(kAudioObjectUnknown)

    static func check(_ err: OSStatus, _ what: String) throws {
        if err != noErr { throw CAError(status: err, what: what) }
    }

    static func address(_ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func read<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                        initial: T) throws -> T {
        var addr = address(selector, scope: scope)
        var size = UInt32(MemoryLayout<T>.size)
        var value = initial
        try check(AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value), "read property")
        return value
    }

    static func readIDs(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) throws -> [AudioObjectID] {
        var addr = address(selector, scope: scope)
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size), "read size")
        let count = Int(size) / MemoryLayout<AudioObjectID>.stride
        if count == 0 { return [] }
        var ids = [AudioObjectID](repeating: 0, count: count)
        try check(AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &ids), "read list")
        return ids
    }

    static func readString(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> String {
        var addr = address(selector)
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var str: Unmanaged<CFString>? = nil
        try check(AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &str), "read string")
        guard let s = str?.takeRetainedValue() else { throw CAError(status: -1, what: "read string") }
        return s as String
    }

    static func defaultOutputDevice() -> AudioObjectID {
        (try? read(system, kAudioHardwarePropertyDefaultOutputDevice, initial: unknown)) ?? unknown
    }

    /// Every process Core Audio currently knows about as an audio client.
    static func audioProcesses() -> [AudioProcess] {
        let ids = (try? readIDs(system, kAudioHardwarePropertyProcessObjectList)) ?? []
        return ids.map { id in
            let pid = (try? read(id, kAudioProcessPropertyPID, initial: pid_t(0))) ?? 0
            let bundleID = (try? readString(id, kAudioProcessPropertyBundleID)) ?? ""
            let path = executablePath(pid)
            return AudioProcess(
                objectID: id,
                pid: pid,
                bundleID: bundleID,
                isRunningOutput: ((try? read(id, kAudioProcessPropertyIsRunningOutput, initial: UInt32(0))) ?? 0) != 0,
                executable: (path as NSString).lastPathComponent,
                executablePath: path,
                ownerBundleID: AppOwner.ownerBundleID(executablePath: path, fallback: bundleID)
            )
        }
    }

    static func executablePath(_ pid: pid_t) -> String {
        var buf = [CChar](repeating: 0, count: 4096)
        guard pid > 0, proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return "" }
        return String(cString: buf)
    }

    /// "ch0+ch1+..." channel counts per stream in a scope, for layout diagnostics.
    static func streamLayout(_ device: AudioObjectID, scope: AudioObjectPropertyScope) -> String {
        let streams = (try? readIDs(device, kAudioDevicePropertyStreams, scope: scope)) ?? []
        let chans = streams.map { s -> String in
            let fmt = try? read(s, kAudioStreamPropertyVirtualFormat, initial: AudioStreamBasicDescription())
            return fmt.map { "\($0.mChannelsPerFrame)ch@\(Int($0.mSampleRate))" } ?? "?"
        }
        return "\(streams.count) streams [\(chans.joined(separator: ", "))]"
    }
}
