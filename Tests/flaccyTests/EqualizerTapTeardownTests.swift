import AVFoundation
import FlaccyCore
import XCTest
@testable import flaccy

/// MediaToolbox can take a tap down on one thread while its render callback is
/// still running on another. Flaccy 2.3.1 freed the callback's table of channel
/// pointers then, and the loop wrote the next sample wherever the memory's new
/// owner pointed (crash e4831730952e270e).
nonisolated final class EqualizerTapTeardownTests: XCTestCase {

    private static let channels = 2
    private static let frames = 1_500_000
    private static let sample: Float = 0.25

    private final class Render: @unchecked Sendable {
        let samples: UnsafeMutablePointer<Float>
        let list = AudioBufferList.allocate(maximumBuffers: channels)
        let done = DispatchSemaphore(value: 0)

        init() {
            samples = .allocate(capacity: channels * frames)
            samples.initialize(repeating: sample, count: channels * frames)
            for channel in 0..<channels {
                list[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: samples + channel * frames)
            }
        }

        deinit {
            samples.deallocate()
            free(list.unsafeMutablePointer)
        }
    }

    private var format: AudioStreamBasicDescription {
        AudioStreamBasicDescription(
            mSampleRate: 44_100,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: UInt32(Self.channels),
            mBitsPerChannel: 32,
            mReserved: 0
        )
    }

    private func preparedContext() -> EqualizerTapContext {
        let box = EqualizerConfigBox()
        let bell = EqualizerBand(type: .bell, frequency: 1_000, gain: 3, q: 1)
        box.write(EqualizerConfig(version: 1, isEngaged: true, bands: Array(repeating: bell, count: 10), preampDecibels: -6, peakGuard: true))
        let context = EqualizerTapContext(box: box, songGain: SongGainBox(tenths: 0), startsEngaged: true)
        context.prepare(format: format)
        return context
    }

    func testUnprepareLeavesTheRenderUnderWayItsMemory() {
        assertTheRenderSurvives { $0.unprepare() }
    }

    func testPreparingAgainLeavesTheRenderUnderWayItsMemory() {
        let format = format
        assertTheRenderSurvives { $0.prepare(format: format) }
    }

    /// Runs one long callback, does `teardown` in the middle of it, then takes
    /// every small block the allocator has free and points it at a decoy: a
    /// loop that reads its table from freed memory works on the decoy from there.
    private func assertTheRenderSurvives(_ teardown: (EqualizerTapContext) -> Void) {
        let context = preparedContext()
        let render = Render()
        let decoy = UnsafeMutablePointer<Float>.allocate(capacity: Self.frames)
        decoy.initialize(repeating: Self.sample, count: Self.frames)
        defer { decoy.deallocate() }

        Thread.detachNewThread {
            context.process(render.list.unsafeMutablePointer, frames: Self.frames, startOfStream: true)
            render.done.signal()
        }
        waitForTheFirstSample(of: render)
        teardown(context)
        let blocks = (0..<50_000).map { _ in
            let block = UnsafeMutablePointer<UnsafeMutablePointer<Float>>.allocate(capacity: Self.channels)
            block.initialize(repeating: decoy, count: Self.channels)
            return block
        }
        XCTAssertEqual(render.done.wait(timeout: .now()), .timedOut, "the callback ended before the teardown, so nothing was tested")
        XCTAssertEqual(render.done.wait(timeout: .now() + 60), .success)
        blocks.forEach { $0.deallocate() }

        XCTAssertNil((0..<Self.frames).first { decoy[$0] != Self.sample }, "the callback wrote through a freed table")
        for channel in 0..<Self.channels {
            let last = render.samples[(channel + 1) * Self.frames - 1]
            XCTAssertNotEqual(last, Self.sample, "channel \(channel) was not rendered to its end")
        }
        context.unprepare()
    }

    private func waitForTheFirstSample(of render: Render) {
        let deadline = Date().addingTimeInterval(10)
        while render.samples[0] == Self.sample {
            guard Date() < deadline else { return XCTFail("the callback never began") }
            usleep(100)
        }
    }
}
