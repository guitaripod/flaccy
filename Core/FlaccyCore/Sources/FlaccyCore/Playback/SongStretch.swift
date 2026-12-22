#if canImport(AVFoundation) && !os(watchOS)
import AVFoundation

/// Decodes a stretch of a song the way the player does.
///
/// `AVAudioFile` stays open and seeks, which makes it the quicker way to the same sound, but an iPhone's cannot open Vorbis,
/// which its player decodes. This reads whatever the player plays and opens the song anew for every stretch. watchOS has no
/// `AVAssetReader`.
public enum SongStretch {

    public enum Failure: Error, Equatable {
        case noAudio
        case outOfRange
        case unreadable(String)
    }

    /// How much before the stretch is decoded with it, and thrown away. A decoder needs a moment to come to the right sound, and
    /// what the reader leaves out at the start of a range falls in there.
    private static let lead = 0.5

    /// `seconds` of the song from `start` on, at the song's own rate and in at most two channels. Shorter where the song ends
    /// first, and `outOfRange` when it ends before `start`. The song's length is asked for, because a decoder may fill the last
    /// block of sound up with silence.
    public static func decode(_ url: URL, from start: Double, seconds: Double) async throws -> sending AVAudioPCMBuffer {
        let asset = SongAsset.file(at: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first,
              let stream = try await track.load(.formatDescriptions).first?.audioStreamBasicDescription,
              stream.mSampleRate > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: stream.mSampleRate, channels: min(stream.mChannelsPerFrame, 2))
        else { throw Failure.noAudio }
        let length = min(seconds, try await asset.load(.duration).seconds - start)
        guard start >= 0, length > 0,
              let stretch = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount((length * format.sampleRate).rounded(.up)))
        else { throw Failure.outOfRange }
        let lead = min(start, Self.lead)
        let decoded = try samples(of: track, in: asset, from: start - lead, seconds: lead + length, as: format)
        fill(stretch, from: decoded, lead: Int((lead * format.sampleRate).rounded()))
        guard stretch.frameLength > 0 else { throw Failure.outOfRange }
        return stretch
    }

    /// The range decoded to floats, the channels taking turns.
    private static func samples(
        of track: AVAssetTrack, in asset: AVAsset, from start: Double, seconds: Double, as format: AVAudioFormat
    ) throws -> [Float] {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 1_000_000), duration: CMTime(seconds: seconds, preferredTimescale: 1_000_000))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: Int(format.channelCount),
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
        var samples: [Float] = []
        while let piece = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = piece.dataBuffer else { continue }
            samples += try [Float](unsafeUninitializedCapacity: block.dataLength / MemoryLayout<Float>.size) { room, count in
                count = room.count
                try block.copyDataBytes(to: UnsafeMutableRawBufferPointer(room))
            }
        }
        guard reader.status == .completed else {
            throw Failure.unreadable(reader.error?.localizedDescription ?? "status \(reader.status.rawValue)")
        }
        return samples
    }

    /// Puts the decoded sound where it belongs. A range that starts within a packet comes without the rest of that packet on an
    /// iPhone or iPad, still stamped with the time that was asked for, while it always ends where it should. So what is missing is
    /// missing in front, up to the length of a lead; more than that means that the file ends early.
    private static func fill(_ stretch: AVAudioPCMBuffer, from samples: [Float], lead: Int) {
        guard let channels = stretch.floatChannelData else { return }
        let width = Int(stretch.format.channelCount)
        let decoded = samples.count / width
        let missing = max(lead + Int(stretch.frameCapacity) - decoded, 0)
        let place = (Double(missing) <= Self.lead * stretch.format.sampleRate ? missing : 0) - lead
        let end = min(place + decoded, Int(stretch.frameCapacity))
        for channel in 0..<width {
            channels[channel].update(repeating: 0, count: Int(stretch.frameCapacity))
            for frame in stride(from: max(place, 0), to: end, by: 1) {
                channels[channel][frame] = samples[(frame - place) * width + channel]
            }
        }
        stretch.frameLength = AVAudioFrameCount(max(end, 0))
    }
}
#endif
