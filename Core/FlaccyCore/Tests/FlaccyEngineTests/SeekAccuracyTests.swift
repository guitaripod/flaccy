import AVFoundation
import FlaccyCore
import XCTest
@testable import FlaccyEngine

/// Plays a FLAC whose bit rate changes sharply halfway, which AVFoundation's guessed seeks miss by many seconds, and
/// times how long the song really goes on after a seek. A guess lands too early in a song that starts quiet and too
/// late in one that starts loud.
final class SeekAccuracyTests: XCTestCase {

    private static let length: TimeInterval = 60

    @MainActor func testASeekToTheEndOfAFileEndsTheSong() async throws {
        let left = try await secondsLeft(afterSeekingTo: Self.length, startsLoud: false, source: .file)
        XCTAssertLessThan(left, 1.5)
    }

    @MainActor func testASeekIntoAFileLeavesWhatTheClockSays() async throws {
        let left = try await secondsLeft(afterSeekingTo: Self.length - 4, startsLoud: true, source: .file)
        XCTAssertEqual(left, 4, accuracy: 1.2)
    }

    @MainActor func testASeekToTheEndOfAStreamEndsTheSong() async throws {
        let left = try await secondsLeft(afterSeekingTo: Self.length, startsLoud: false, source: .stream)
        XCTAssertLessThan(left, 1.5)
    }

    @MainActor func testAStreamThatArrivedWholeSeeksLikeAFile() async throws {
        let left = try await secondsLeft(afterSeekingTo: Self.length - 4, startsLoud: true, source: .streamThenFile)
        XCTAssertEqual(left, 4, accuracy: 1.2)
    }

    func testOnlyAHugeFileKeepsTheGuess() {
        XCTAssertTrue(SongAsset.wantsPreciseTiming(pathExtension: "flac", bytes: 20_000_000))
        XCTAssertTrue(SongAsset.wantsPreciseTiming(pathExtension: "mp3", bytes: nil))
        XCTAssertFalse(SongAsset.wantsPreciseTiming(pathExtension: "flac", bytes: SongAsset.preciseByteLimit + 1))
        XCTAssertTrue(SongAsset.wantsPreciseTiming(pathExtension: "OPUS", bytes: SongAsset.preciseByteLimit + 1))
    }

    private enum Source { case file, stream, streamThenFile }

    @MainActor private func secondsLeft(
        afterSeekingTo time: TimeInterval, startsLoud: Bool, source: Source
    ) async throws -> TimeInterval {
        let file = try Self.makeSong(startsLoud: startsLoud)
        defer { try? FileManager.default.removeItem(at: file) }
        let host = StubHost(file: file)
        let engine = PlaybackEngine()
        engine.host = host
        engine.autoplaySimilarWhenQueueEnds = false
        #if os(macOS)
        engine.volume = 0
        #endif
        let url = source == .file ? file : RemoteTrackPath(serverID: "seek-test", songID: "song").assetURL
        engine.play([Track(
            fileURL: url, title: "Seek", artist: "Test", albumTitle: "Test", albumArtist: nil, trackNumber: 1,
            duration: Self.length, artwork: nil, dbID: nil
        )], startingAt: 0)
        try await waitUntil(10) { engine.currentTime > 0.3 }
        host.isWhole = source == .streamThenFile

        let landed = expectation(description: "the seek lands")
        engine.seekSmooth(to: CMTime(seconds: time, preferredTimescale: 600), tolerance: .zero) { finished in
            XCTAssertTrue(finished)
            landed.fulfill()
        }
        XCTAssertTrue(engine.isPlaying)
        if source == .streamThenFile { XCTAssertEqual(engine.currentTime, time, accuracy: 0.5) }
        await fulfillment(of: [landed], timeout: 10)
        let start = Date()
        try await waitUntil(15) { host.finished }
        engine.player?.pause()
        return Date().timeIntervalSince(start)
    }

    @MainActor private func waitUntil(_ seconds: TimeInterval, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
    }

    /// A song that is loud noise for one half and near silence for the other.
    private static func makeSong(startsLoud: Bool) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("seek-\(UUID().uuidString).flac")
        let rate = 44_100.0
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatFLAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16,
        ])
        let frames = AVAudioFrameCount(rate)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
        buffer.frameLength = frames
        var generator = SystemRandomNumberGenerator()
        for second in 0..<Int(length) {
            let level: Float = (second < Int(length) / 2) == startsLoud ? 0.5 : 0.002
            for channel in 0..<2 {
                let samples = try XCTUnwrap(buffer.floatChannelData)[channel]
                for frame in 0..<Int(frames) { samples[frame] = Float.random(in: -level...level, using: &generator) }
            }
            try file.write(from: buffer)
        }
        return url
    }

    @MainActor private final class StubHost: PlaybackEngineHost {
        let file: URL
        var isWhole = false
        private(set) var finished = false
        private let loader: FileStream

        init(file: URL) {
            self.file = file
            loader = FileStream(file: file)
        }

        var libraryRoot: URL { file.deletingLastPathComponent() }
        func isPlaybackGated() -> Bool { false }
        func attachEqualizer(to item: AVPlayerItem, for track: Track) {}
        func isWholeOnDevice(_ track: Track) -> Bool { isWhole }
        func remoteAsset(for track: Track) -> AVURLAsset {
            if isWhole { return SongAsset.file(at: file) }
            let asset = AVURLAsset(url: track.fileURL)
            asset.resourceLoader.setDelegate(loader, queue: loader.queue)
            return asset
        }
        func activateAudioSession() -> Bool { true }
        var interruptionResume: InterruptionResume { .standard }
        func interruptionDidBegin() {}
        func playFeedback(_ kind: PlaybackFeedbackKind) {}
        func playbackStateDidUpdate() {}
        func trackDidStart(_ track: Track) {}
        func trackWillBeSkipped() {}
        func trackDidFinishNaturally() { finished = true }
        func playbackDidProgress() {}
        func artworkIsNeeded(for track: Track) {}
        func restoredTrack(from record: TrackRecord, artworkByAlbum: inout [String: PlatformImage?]) -> Track {
            preconditionFailure("These tests restore no queue")
        }
        func libraryTracks() -> [Track] { [] }
    }

    /// Serves a file through a resource loader, the way a song on a server reaches the player.
    private final class FileStream: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
        let queue = DispatchQueue(label: "seek-accuracy-stream")
        private let file: URL

        init(file: URL) { self.file = file }

        func resourceLoader(
            _ resourceLoader: AVAssetResourceLoader,
            shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest
        ) -> Bool {
            guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
            if let information = request.contentInformationRequest {
                information.contentType = "org.xiph.flac"
                information.contentLength = Int64(data.count)
                information.isByteRangeAccessSupported = true
            }
            if let wanted = request.dataRequest {
                let start = Int(wanted.requestedOffset)
                let end = wanted.requestsAllDataToEndOfResource ? data.count : min(data.count, start + wanted.requestedLength)
                wanted.respond(with: data.subdata(in: start..<end))
            }
            request.finishLoading()
            return true
        }
    }
}
