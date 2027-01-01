import AVFoundation
import FlaccyCore
import XCTest
@testable import FlaccyEngine
@testable import flaccy

/// What a picture that moves with the music asks the engine, with real files and a real player: which second of the song is
/// heard at a moment, and which song starts by itself after it, so that one can be read ahead.
nonisolated final class PlaybackClockTests: XCTestCase {

    private var folder: URL!
    private var host: TimingHost!
    private var engine: PlaybackEngine!

    @MainActor override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("PlaybackClock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        host = TimingHost(libraryRoot: folder)
        engine = PlaybackEngine()
        engine.host = host
    }

    @MainActor override func tearDown() async throws {
        engine.handleDeletedTracks(Set(engine.queue.map(\.fileURL)))
        try FileManager.default.removeItem(at: folder)
    }

    @MainActor func testTheClockSaysWhichSecondOfTheSongIsHeard() async throws {
        XCTAssertNil(engine.playingTimebase)
        engine.play([try song("First")], startingAt: 0)
        try await wait { (self.engine.playingTimebase?.rate ?? 0) > 0 && self.engine.currentTime > 0.3 }
        let clock = try XCTUnwrap(engine.playingTimebase)
        XCTAssertEqual(clock.time.seconds, engine.currentTime, accuracy: 0.1)

        engine.togglePlayPause()
        try await wait { clock.rate == 0 }
        let stoodAt = clock.time.seconds
        try await Task.sleep(for: .seconds(0.3))
        XCTAssertEqual(clock.time.seconds, stoodAt, accuracy: 0.001, "a paused song stands still")
    }

    @MainActor func testTheSongThatFollowsByItselfIsKnownWithItsStartAndItsStop() async throws {
        host.times = ["Second": SongTimes(startMs: 1_000, stopMs: 2_500)]
        engine.play([try song("First"), try song("Second")], startingAt: 0)
        try await wait { self.engine.upcoming != nil }
        let next = try XCTUnwrap(engine.upcoming)
        XCTAssertEqual(next.track.title, "Second")
        XCTAssertEqual(next.start, 1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(next.stop), 2.5, accuracy: 0.001)

        engine.setSleepTimerEndOfTrack()
        XCTAssertNil(engine.upcoming, "the music ends with this song")
        engine.cancelSleepTimer()
        XCTAssertEqual(engine.upcoming?.track.title, "Second")

        try await wait { self.engine.currentIndex == 1 && (self.engine.playingTimebase?.rate ?? 0) > 0 }
        XCTAssertNil(engine.upcoming, "nothing follows the last song")
        XCTAssertGreaterThan(try XCTUnwrap(engine.playingTimebase).time.seconds, 0.9, "it starts where it was set to")
    }

    @MainActor private func wait(seconds: Double = 10, _ isSo: () -> Bool) async throws {
        let end = CACurrentMediaTime() + seconds
        while !isSo(), CACurrentMediaTime() < end { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(isSo(), "waited \(seconds) s for it")
    }

    /// Four seconds of silence on disk.
    @MainActor private func song(_ title: String) throws -> Track {
        let url = folder.appendingPathComponent("\(title).wav")
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
        ])
        let silence = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4 * 44_100))
        silence.frameLength = silence.frameCapacity
        try file.write(from: silence)
        return Track(
            fileURL: url, title: title, artist: "Artist", albumTitle: "Album", albumArtist: nil, trackNumber: 1, duration: 4, artwork: nil,
            dbID: nil
        )
    }

    private final class TimingHost: PlaybackEngineHost {
        let libraryRoot: URL
        /// Where songs were set to start and stop, by their titles.
        var times: [String: SongTimes] = [:]

        init(libraryRoot: URL) { self.libraryRoot = libraryRoot }

        func songTimes(for track: Track) -> SongTimes? { times[track.title] }
        func isPlaybackGated() -> Bool { false }
        func attachEqualizer(to item: AVPlayerItem, for track: Track) {}
        func remoteAsset(for track: Track) -> AVURLAsset { AVURLAsset(url: track.fileURL) }
        func activateAudioSession() -> Bool { true }
        var interruptionResume: InterruptionResume { .standard }
        func interruptionDidBegin() {}
        func playFeedback(_ kind: PlaybackFeedbackKind) {}
        func playbackStateDidUpdate() {}
        func trackDidStart(_ track: Track) {}
        func trackWillBeSkipped() {}
        func trackDidFinishNaturally() {}
        func playbackDidProgress() {}
        func artworkIsNeeded(for track: Track) {}
        func restoredTrack(from record: TrackRecord, artworkByAlbum: inout [String: PlatformImage?]) -> Track {
            Track.from(record: record, artwork: nil)
        }
        func libraryTracks() -> [Track] { [] }
    }
}
