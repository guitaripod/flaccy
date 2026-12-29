import AVFoundation
import AudioToolbox
import FlaccyCore
import MediaToolbox
import os

/// The curve the render threads should be running, published by the engine and
/// read by every tap. Immutable once built; a new profile is a new value with a
/// higher `version`.
nonisolated final class EqualizerConfig: @unchecked Sendable {
    let version: UInt64
    let isEngaged: Bool
    let bands: [EqualizerBand]
    let preampDecibels: Double
    let peakGuard: Bool

    init(version: UInt64, isEngaged: Bool, bands: [EqualizerBand], preampDecibels: Double, peakGuard: Bool) {
        self.version = version
        self.isEngaged = isEngaged
        self.bands = bands
        self.preampDecibels = preampDecibels
        self.peakGuard = peakGuard
    }
}

/// Where the engine leaves the current config for the render threads. A render
/// thread only ever tries the lock: if the main thread happens to hold it, that
/// callback keeps the config it already has and picks the new one up on the next.
nonisolated final class EqualizerConfigBox: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock<EqualizerConfig>(
        initialState: EqualizerConfig(version: 0, isEngaged: false, bands: [], preampDecibels: 0, peakGuard: true)
    )

    func write(_ config: EqualizerConfig) {
        lock.withLock { $0 = config }
    }

    func tryRead() -> EqualizerConfig? {
        lock.withLockIfAvailable { $0 }
    }

    func read() -> EqualizerConfig {
        lock.withLock { $0 }
    }

    /// The time of the most recent render callback of any tap. A single aligned
    /// word written by the render thread and read by diagnostics, so a stale
    /// read is harmless.
    let renderTick: UnsafeMutablePointer<UInt64> = {
        let pointer = UnsafeMutablePointer<UInt64>.allocate(capacity: 1)
        pointer.initialize(to: 0)
        return pointer
    }()
}

/// One item's own song volume, in tenths of a decibel, written by the engine
/// and read by that item's tap. The render thread only tries the lock, like
/// the config box, and keeps the level it has when it cannot get it.
nonisolated final class SongGainBox: @unchecked Sendable {
    private let lock: OSAllocatedUnfairLock<Int>

    init(tenths: Int) {
        lock = OSAllocatedUnfairLock(initialState: SongGain.clamped(tenths))
    }

    func write(_ tenths: Int) {
        lock.withLock { $0 = SongGain.clamped(tenths) }
    }

    func read() -> Int {
        lock.withLock { $0 }
    }

    func tryRead() -> Int? {
        lock.withLockIfAvailable { $0 }
    }
}

/// What the screens read back from the audio thread: how loud the output is,
/// whether the guard is acting, and the latest mono samples for the spectrum.
nonisolated struct EqualizerMeter: Equatable, Sendable {
    var peak: Float
    var guardReduced: Bool
}

/// Everything one render callback works with, for the format one `prepare`
/// announced: the kernel, the table of channel pointers it runs over and what
/// was last applied to it. It never outlives its format and is never emptied;
/// `prepare` and `unprepare` only swap it, and the callback under way holds its
/// own reference, so the memory goes when the last of them has let go.
nonisolated private final class EqualizerRenderStage: @unchecked Sendable {
    let kernel: EqualizerKernel
    let channelCount: Int
    let isInterleaved: Bool
    let planes: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    private var appliedVersion: UInt64 = 0
    private var appliedGain = 0

    /// Nil for a format the kernel cannot run on; that audio passes untouched.
    init?(format: AudioStreamBasicDescription) {
        let isFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let channels = Int(format.mChannelsPerFrame)
        guard format.mFormatID == kAudioFormatLinearPCM, isFloat, format.mBitsPerChannel == 32, (1...8).contains(channels) else { return nil }
        kernel = EqualizerKernel(channelCount: channels, sampleRate: format.mSampleRate)
        channelCount = channels
        isInterleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        planes = .allocate(capacity: channels)
    }

    deinit {
        planes.deallocate()
    }

    /// Takes on a newer config or song volume; either one that could not be read is left for the next callback.
    func update(config: EqualizerConfig?, gain: Int?) {
        let gain = gain ?? appliedGain
        guard let config, config.version != appliedVersion || gain != appliedGain else { return }
        apply(config, gain: gain)
    }

    func apply(_ config: EqualizerConfig, gain: Int, startsEngaged: Bool = false) {
        let stage = SongGain.stage(
            isEngaged: config.isEngaged,
            bands: config.bands,
            preampDecibels: config.preampDecibels,
            peakGuard: config.peakGuard,
            tenths: gain
        )
        kernel.configure(
            bands: stage.bands,
            preampDecibels: stage.preampDecibels,
            isEngaged: stage.isEngaged,
            peakGuard: stage.peakGuard,
            startsEngaged: startsEngaged
        )
        appliedVersion = config.version
        appliedGain = gain
    }

    /// Runs the kernel over `bufferList` in place. False when the buffers do not hold the channels the format promised.
    func render(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames: Int) -> Bool {
        let list = UnsafeMutableAudioBufferListPointer(bufferList)
        let stride: Int
        if isInterleaved {
            guard list.count >= 1, let data = list[0].mData else { return false }
            let base = data.assumingMemoryBound(to: Float.self)
            for channel in 0..<channelCount { planes[channel] = base + channel }
            stride = channelCount
        } else {
            guard list.count >= channelCount else { return false }
            for channel in 0..<channelCount {
                guard let data = list[channel].mData else { return false }
                planes[channel] = data.assumingMemoryBound(to: Float.self)
            }
            stride = 1
        }
        kernel.process(planes: UnsafePointer(planes), planeStride: stride, frames: frames)
        return true
    }
}

/// One tap's state: its render stage, and the bookkeeping that tells the engine
/// which tap is the one currently making sound.
///
/// MediaToolbox does not keep its callbacks apart: when an item is let go it
/// can call `unprepare` while `process` is still running on the audio thread.
/// Whatever `process` touches therefore lives in the stage it took hold of.
nonisolated final class EqualizerTapContext: @unchecked Sendable {
    let box: EqualizerConfigBox
    let songGain: SongGainBox
    let startsEngaged: Bool
    private let stageSlot = OSAllocatedUnfairLock<EqualizerRenderStage?>(initialState: nil)
    private(set) var lastProcessTick: UInt64 = 0
    private(set) var framesProcessed: UInt64 = 0
    private(set) var sampleRate: Double = 0
    private(set) var channelCount = 0

    init(box: EqualizerConfigBox, songGain: SongGainBox, startsEngaged: Bool) {
        self.box = box
        self.songGain = songGain
        self.startsEngaged = startsEngaged
    }

    func prepare(format: AudioStreamBasicDescription) {
        sampleRate = format.mSampleRate
        channelCount = Int(format.mChannelsPerFrame)
        let stage = EqualizerRenderStage(format: format)
        stage?.apply(box.read(), gain: songGain.read(), startsEngaged: startsEngaged)
        stageSlot.withLock { $0 = stage }
        guard stage != nil else { return }
        EqualizerTapRegistry.shared.register(self)
    }

    func unprepare() {
        EqualizerTapRegistry.shared.unregister(self)
        stageSlot.withLock { $0 = nil }
    }

    func process(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames: Int, startOfStream: Bool) {
        guard frames > 0, let stage = stageSlot.withLockIfAvailable({ $0 }).flatMap({ $0 }) else { return }
        stage.update(config: box.tryRead(), gain: songGain.tryRead())
        if startOfStream { stage.kernel.reset() }
        guard stage.render(bufferList, frames: frames) else { return }
        framesProcessed &+= UInt64(frames)
        let now = mach_absolute_time()
        lastProcessTick = now
        box.renderTick.pointee = now
    }

    func meter() -> EqualizerMeter? {
        stageSlot.withLock { $0 }.map { EqualizerMeter(peak: $0.kernel.blockPeak, guardReduced: $0.kernel.guardReduced) }
    }

    func copyAnalysis(into output: UnsafeMutablePointer<Float>, count: Int) -> Bool {
        guard let stage = stageSlot.withLock({ $0 }) else { return false }
        stage.kernel.copyAnalysis(into: output, count: count)
        return true
    }
}

/// Every prepared tap, so the screens can find the one that is playing.
nonisolated final class EqualizerTapRegistry: @unchecked Sendable {
    static let shared = EqualizerTapRegistry()

    private let lock = OSAllocatedUnfairLock<[ObjectIdentifier: Weak]>(initialState: [:])

    private struct Weak {
        weak var context: EqualizerTapContext?
    }

    func register(_ context: EqualizerTapContext) {
        lock.withLock { $0[ObjectIdentifier(context)] = Weak(context: context) }
    }

    func unregister(_ context: EqualizerTapContext) {
        lock.withLock { _ = $0.removeValue(forKey: ObjectIdentifier(context)) }
    }

    /// The tap that processed audio most recently, which is the one making sound.
    func playingContext() -> EqualizerTapContext? {
        lock.withLock { contexts in
            contexts.values.compactMap(\.context).max { $0.lastProcessTick < $1.lastProcessTick }
        }
    }

    var preparedCount: Int {
        lock.withLock { $0.values.compactMap(\.context).count }
    }
}

/// The C callbacks MediaToolbox wants, and the one place a tap is created.
nonisolated enum EqualizerTapFactory {

    /// `startsEngaged` is true for a tap on an item that has not begun playing,
    /// so the curve and the song's own volume are in force from its first
    /// sample; a tap added under a song already playing fades in instead.
    static func makeTap(box: EqualizerConfigBox, songGain: SongGainBox, startsEngaged: Bool) -> MTAudioProcessingTap? {
        let context = EqualizerTapContext(box: box, songGain: songGain, startsEngaged: startsEngaged)
        let retained = Unmanaged.passRetained(context)
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: retained.toOpaque(),
            init: tapInit,
            finalize: tapFinalize,
            prepare: tapPrepare,
            unprepare: tapUnprepare,
            process: tapProcess
        )
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        guard status == noErr, let tap else {
            retained.release()
            return nil
        }
        return tap
    }

    private static let tapInit: MTAudioProcessingTapInitCallback = { _, clientInfo, tapStorageOut in
        tapStorageOut.pointee = clientInfo
    }

    private static let tapFinalize: MTAudioProcessingTapFinalizeCallback = { tap in
        Unmanaged<EqualizerTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
    }

    private static let tapPrepare: MTAudioProcessingTapPrepareCallback = { tap, _, format in
        let context = Unmanaged<EqualizerTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
        context.prepare(format: format.pointee)
    }

    private static let tapUnprepare: MTAudioProcessingTapUnprepareCallback = { tap in
        let context = Unmanaged<EqualizerTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
        context.unprepare()
    }

    private static let tapProcess: MTAudioProcessingTapProcessCallback = { tap, frames, _, bufferList, framesOut, flagsOut in
        let status = MTAudioProcessingTapGetSourceAudio(tap, frames, bufferList, flagsOut, nil, framesOut)
        guard status == noErr else { return }
        let context = Unmanaged<EqualizerTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
        let startOfStream = flagsOut.pointee & MTAudioProcessingTapFlags(kMTAudioProcessingTapFlag_StartOfStream) != 0
        context.process(bufferList, frames: Int(framesOut.pointee), startOfStream: startOfStream)
    }
}
