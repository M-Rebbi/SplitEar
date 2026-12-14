import CoreAudio
import os
import Foundation

/// Taps a set of processes (muting their normal output), mixes them to mono,
/// and plays them back on the output device with a left/right gain.
nonisolated final class RouteEngine: @unchecked Sendable {
    let name: String

    /// [leftGain, rightGain] — read on the audio thread, written from the UI.
    private let gains: UnsafeMutablePointer<Float>
    /// Diagnostics written by the audio thread, read by `logStats()`. Torn reads are fine.
    private let stats: UnsafeMutablePointer<Double>
    private let queue: DispatchQueue
    private var lastCalls: Double = 0

    private var tapID = CA.unknown
    private var aggregateID = CA.unknown
    private var procID: AudioDeviceIOProcID?

    init(name: String) {
        self.name = name
        gains = .allocate(capacity: 2)
        gains.initialize(repeating: 1, count: 2)
        stats = .allocate(capacity: Stat.count)
        stats.initialize(repeating: 0, count: Stat.count)
        queue = DispatchQueue(label: "SplitEar.\(name)", qos: .userInteractive)
    }

    deinit {
        stop()
        gains.deallocate()
        stats.deallocate()
    }

    /// Slots in `stats`.
    enum Stat {
        static let calls = 0, inBuffers = 1, outBuffers = 2, inCh = 3, outCh = 4
        static let inFrames = 5, outFrames = 6, tapRMS = 7, outL = 8, outR = 9
        static let earlyReturns = 10   // render bailed out (layout mismatch / nil data)
        static let nonSilent = 11      // buffers since last log whose tap RMS > 1e-5
        static let count = 12
        // tapRMS / outL / outR hold the *peak* per-buffer RMS since the last log.
    }

    var isRunning: Bool { aggregateID != CA.unknown }

    /// Call about once a second from a non-audio thread.
    func logStats() {
        guard isRunning else { return }
        let s = stats
        let calls = s[Stat.calls]
        let line = String(format: "[%@] ioproc calls=%d (+%d/s) | in: %d bufs, buf[skip] %dch %dfr | out: %d bufs, %dch %dfr | peak tapRMS=%.5f outRMS L=%.5f R=%.5f | nonSilent=%d/%d | earlyReturns=%d",
                          name, Int(calls), Int(calls - lastCalls),
                          Int(s[Stat.inBuffers]), Int(s[Stat.inCh]), Int(s[Stat.inFrames]),
                          Int(s[Stat.outBuffers]), Int(s[Stat.outCh]), Int(s[Stat.outFrames]),
                          s[Stat.tapRMS], s[Stat.outL], s[Stat.outR],
                          Int(s[Stat.nonSilent]), Int(calls - lastCalls), Int(s[Stat.earlyReturns]))
        Log.engine.info("\(line, privacy: .public)")
        lastCalls = calls
        // Reset the per-interval peaks (racy with the audio thread; fine for diagnostics).
        s[Stat.tapRMS] = 0; s[Stat.outL] = 0; s[Stat.outR] = 0; s[Stat.nonSilent] = 0
    }

    /// pan: -1 = left ear only, 0 = both, +1 = right ear only.
    func set(pan: Float, volume: Float) {
        gains[0] = volume * min(1, 1 - pan)
        gains[1] = volume * min(1, 1 + pan)
    }

    func start(processes: [AudioObjectID], output: AudioObjectID) throws {
        stop()
        guard !processes.isEmpty, output != CA.unknown else {
            Log.engine.info("[\(self.name, privacy: .public)] not started: \(processes.count) processes, output=\(output)")
            return
        }
        for i in 0..<Stat.count { stats[i] = 0 }
        lastCalls = 0

        let outputUID = try CA.readString(output, kAudioDevicePropertyDeviceUID)
        Log.engine.info("[\(self.name, privacy: .public)] start: processes=\(processes, privacy: .public) output=\(output) uid=\(outputUID, privacy: .public) device in=\(CA.streamLayout(output, scope: kAudioObjectPropertyScopeInput), privacy: .public) out=\(CA.streamLayout(output, scope: kAudioObjectPropertyScopeOutput), privacy: .public)")

        // 1. Tap the processes and silence their normal output.
        let tapDesc = CATapDescription(stereoMixdownOfProcesses: processes)
        tapDesc.name = "SplitEar \(name)"
        tapDesc.isPrivate = true
        tapDesc.muteBehavior = .mutedWhenTapped
        var tap = CA.unknown
        let tapErr = AudioHardwareCreateProcessTap(tapDesc, &tap)
        Log.engine.info("[\(self.name, privacy: .public)] AudioHardwareCreateProcessTap -> \(tapErr) tapID=\(tap) uuid=\(tapDesc.uuid.uuidString, privacy: .public)")
        try CA.check(tapErr, "Create tap (\(name))")
        tapID = tap
        if let fmt = try? CA.read(tap, kAudioTapPropertyFormat, initial: AudioStreamBasicDescription()) {
            Log.engine.info("[\(self.name, privacy: .public)] tap format: \(fmt.mChannelsPerFrame)ch \(fmt.mSampleRate)Hz flags=\(fmt.mFormatFlags) bytesPerFrame=\(fmt.mBytesPerFrame)")
        }

        // 2. Private aggregate device: tap as input, headphones as output.
        let aggDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "SplitEar \(name)",
            kAudioAggregateDeviceUIDKey: "SplitEar-\(name)-\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: outputUID]
            ],
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: tapDesc.uuid.uuidString,
                 kAudioSubTapDriftCompensationKey: true]
            ],
        ]
        var agg = CA.unknown
        let aggErr = AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &agg)
        Log.engine.info("[\(self.name, privacy: .public)] AudioHardwareCreateAggregateDevice -> \(aggErr) aggID=\(agg)")
        try CA.check(aggErr, "Create aggregate (\(name))")
        aggregateID = agg

        // The output device's own input streams (e.g. a headset mic) come first; skip them.
        let skip = ((try? CA.readIDs(output, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput)) ?? []).count
        Log.engine.info("[\(self.name, privacy: .public)] aggregate in=\(CA.streamLayout(agg, scope: kAudioObjectPropertyScopeInput), privacy: .public) out=\(CA.streamLayout(agg, scope: kAudioObjectPropertyScopeOutput), privacy: .public) skip=\(skip)")

        // 3. Render callback.
        let g = gains, st = stats
        var proc: AudioDeviceIOProcID?
        let procErr = AudioDeviceCreateIOProcIDWithBlock(&proc, agg, queue) { _, input, _, output, _ in
            RouteEngine.render(input: input, output: output, skip: skip, gains: g, stats: st)
        }
        Log.engine.info("[\(self.name, privacy: .public)] AudioDeviceCreateIOProcIDWithBlock -> \(procErr)")
        try CA.check(procErr, "Create IOProc (\(name))")
        procID = proc
        let startErr = AudioDeviceStart(agg, proc)
        Log.engine.info("[\(self.name, privacy: .public)] AudioDeviceStart -> \(startErr)")
        try CA.check(startErr, "Start (\(name))")
    }

    func stop() {
        if aggregateID != CA.unknown || tapID != CA.unknown {
            Log.engine.info("[\(self.name, privacy: .public)] stop (agg=\(self.aggregateID) tap=\(self.tapID))")
        }
        if aggregateID != CA.unknown {
            if let p = procID {
                AudioDeviceStop(aggregateID, p)
                AudioDeviceDestroyIOProcID(aggregateID, p)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != CA.unknown {
            AudioHardwareDestroyProcessTap(tapID)
        }
        procID = nil
        aggregateID = CA.unknown
        tapID = CA.unknown
    }

    // MARK: - Audio thread (no allocations, no locks)

    private static func render(input: UnsafePointer<AudioBufferList>,
                               output: UnsafeMutablePointer<AudioBufferList>,
                               skip: Int,
                               gains: UnsafeMutablePointer<Float>,
                               stats: UnsafeMutablePointer<Double>) {
        stats[Stat.calls] += 1
        let outList = UnsafeMutableAudioBufferListPointer(output)
        for buf in outList {
            if let d = buf.mData { memset(d, 0, Int(buf.mDataByteSize)) }
        }
        let inList = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        stats[Stat.inBuffers] = Double(inList.count)
        stats[Stat.outBuffers] = Double(outList.count)
        guard inList.count > skip, outList.count > 0 else { stats[Stat.earlyReturns] += 1; return }

        // --- input (tap, Float32): interleaved stereo, or two mono buffers
        let in0 = inList[skip]
        guard let inP0 = in0.mData?.assumingMemoryBound(to: Float.self) else { stats[Stat.earlyReturns] += 1; return }
        let inCh = max(Int(in0.mNumberChannels), 1)
        let inFrames = Int(in0.mDataByteSize) / (4 * inCh)
        var inP1: UnsafeMutablePointer<Float>? = nil
        if inCh == 1, inList.count > skip + 1 {
            inP1 = inList[skip + 1].mData?.assumingMemoryBound(to: Float.self)
        }

        // --- output (Float32): interleaved, or one buffer per channel
        let out0 = outList[0]
        guard let outP0 = out0.mData?.assumingMemoryBound(to: Float.self) else { stats[Stat.earlyReturns] += 1; return }
        let outCh = max(Int(out0.mNumberChannels), 1)
        let outFrames = Int(out0.mDataByteSize) / (4 * outCh)
        var outP1: UnsafeMutablePointer<Float>? = nil
        if outCh == 1, outList.count > 1 {
            outP1 = outList[1].mData?.assumingMemoryBound(to: Float.self)
        }

        let gl = gains[0], gr = gains[1]
        let frames = min(inFrames, outFrames)
        stats[Stat.inCh] = Double(inCh); stats[Stat.outCh] = Double(outCh)
        stats[Stat.inFrames] = Double(inFrames); stats[Stat.outFrames] = Double(outFrames)
        var sumIn: Float = 0, sumL: Float = 0, sumR: Float = 0

        for i in 0..<frames {
            let l: Float, r: Float
            if inCh >= 2 {
                l = inP0[i * inCh]; r = inP0[i * inCh + 1]
            } else if let p1 = inP1 {
                l = inP0[i]; r = p1[i]
            } else {
                l = inP0[i]; r = l
            }
            let mono = 0.5 * (l + r)
            sumIn += mono * mono
            sumL += (mono * gl) * (mono * gl)
            sumR += (mono * gr) * (mono * gr)

            if outCh >= 2 {
                outP0[i * outCh] = mono * gl
                outP0[i * outCh + 1] = mono * gr
            } else if let p1 = outP1 {
                outP0[i] = mono * gl
                p1[i] = mono * gr
            } else {
                outP0[i] = mono * max(gl, gr)
            }
        }
        if frames > 0 {
            let n = Float(frames)
            let rIn = Double((sumIn / n).squareRoot())
            let rL = Double((sumL / n).squareRoot()), rR = Double((sumR / n).squareRoot())
            stats[Stat.tapRMS] = max(stats[Stat.tapRMS], rIn)
            stats[Stat.outL] = max(stats[Stat.outL], rL)
            stats[Stat.outR] = max(stats[Stat.outR], rR)
            if rIn > 1e-5 { stats[Stat.nonSilent] += 1 }
        }
    }
}
