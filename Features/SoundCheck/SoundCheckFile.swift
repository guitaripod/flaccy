import AVFoundation
import FlaccyCore
import FlaccyEngine
import Foundation

/// Measures one audio file's loudness: decodes it to 32-bit float at its own
/// rate and channel count and runs every sample through `LoudnessMeter`.
nonisolated enum SoundCheckFile {

    enum Failure: Error {
        case noAudio
        case unreadable(String)
    }

    /// The file's size and modification time, which say whether a measurement still holds.
    static func stamp(of url: URL) -> (sizeBytes: Int64, modifiedMs: Int64)? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize else { return nil }
        let modified = values.contentModificationDate.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) } ?? 0
        return (Int64(size), modified)
    }

    /// Decodes and measures the whole file. Throws when it holds no audio or
    /// cannot be decoded, and stops early with `CancellationError` when the task is cancelled.
    static func measure(_ url: URL) async throws -> SoundCheckMeasurement {
        guard let stamp = stamp(of: url) else { throw Failure.unreadable("missing") }
        let asset = SongAsset.reading(url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw Failure.noAudio }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Failure.unreadable("output") }
        reader.add(output)
        guard reader.startReading() else { throw Failure.unreadable(reader.error?.localizedDescription ?? "start") }
        defer { reader.cancelReading() }
        var meter: LoudnessMeter?
        while let buffer = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            if meter == nil {
                guard let format = CMSampleBufferGetFormatDescription(buffer),
                      let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee
                else { throw Failure.unreadable("format") }
                meter = LoudnessMeter(sampleRate: description.mSampleRate, channels: Int(description.mChannelsPerFrame))
            }
            try feed(buffer, into: &meter!)
        }
        guard reader.status == .completed, let meter else {
            throw Failure.unreadable(reader.error?.localizedDescription ?? "status \(reader.status.rawValue)")
        }
        let result = meter.result()
        return SoundCheckMeasurement(sizeBytes: stamp.sizeBytes, modifiedMs: stamp.modifiedMs, lufs: result.lufs, peak: result.peak)
    }

    private static func feed(_ buffer: CMSampleBuffer, into meter: inout LoudnessMeter) throws {
        guard let block = CMSampleBufferGetDataBuffer(buffer) else { return }
        var length = 0
        var pointer: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer) == noErr,
              let pointer else { throw Failure.unreadable("block") }
        if CMBlockBufferIsRangeContiguous(block, atOffset: 0, length: length) {
            pointer.withMemoryRebound(to: Float.self, capacity: length / 4) {
                meter.feed(UnsafeBufferPointer(start: $0, count: length / 4))
            }
        } else {
            var samples = [Float](repeating: 0, count: length / 4)
            let status = samples.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
            }
            guard status == noErr else { throw Failure.unreadable("copy") }
            meter.feed(samples)
        }
    }
}
