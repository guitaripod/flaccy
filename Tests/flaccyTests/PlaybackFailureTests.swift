import AVFoundation
import FlaccyCore
import XCTest
@testable import FlaccyEngine
@testable import flaccy

/// Songs that cannot play, with real files and a real player: a damaged song is left for the next one, a queue without a
/// playable song stops instead of going round, and nothing ever starts by itself while the music is paused or another
/// app has the sound.
nonisolated final class PlaybackFailureTests: XCTestCase {

    private var folder: URL!
    private var host: RecordingHost!
    private var engine: PlaybackEngine!

    @MainActor override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("PlaybackFailure-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        host = RecordingHost(libraryRoot: folder)
        engine = PlaybackEngine()
        engine.host = host
    }

    @MainActor override func tearDown() async throws {
        engine.handleDeletedTracks(Set(engine.queue.map(\.fileURL)))
        try FileManager.default.removeItem(at: folder)
    }

    @MainActor func testARestoredSongWhoseFileIsGoneWaitsForPlay() async throws {
        let gone = track("Gone"), next = try song("Next")
        engine.setQueueForExercise([gone, next], currentIndex: 0)
        engine.rebuildPlayerPaused(at: 42)
        await settle()

        XCTAssertEqual(engine.currentIndex, 0)
        XCTAssertFalse(engine.isPlaying)
        XCTAssertEqual(engine.currentTime, 42)
        XCTAssertEqual(host.started, [])
        XCTAssertEqual(host.failures, [])

        engine.togglePlayPause()
        await wait { self.engine.currentIndex == 1 && self.engine.currentTime > 0.2 }
        XCTAssertEqual(host.failures, ["Gone 1"])
        XCTAssertEqual(host.started, ["Next"])
    }

    @MainActor func testASongOnAServerThatFailsWhilePausedNeverStartsTheNextOne() async throws {
        let streamed = track("Streamed", url: RemoteTrackPath(serverID: "server", songID: "one").assetURL)
        engine.setQueueForExercise([streamed, try song("Next")], currentIndex: 0)
        engine.rebuildPlayerPaused(at: 10)
        await settle()

        XCTAssertEqual(engine.currentIndex, 0)
        XCTAssertFalse(engine.isPlaying)
        XCTAssertEqual(host.started, [])
    }

    @MainActor func testADamagedSongIsLeftForTheNextOne() async throws {
        engine.play([try song("First"), try damagedSong("Damaged"), try song("Last")], startingAt: 1)
        await wait { self.engine.currentIndex == 2 && self.engine.currentTime > 1.3 }

        XCTAssertTrue(engine.isPlaying)
        XCTAssertEqual(host.failures, ["Damaged 1"])
        XCTAssertEqual(host.started, ["Damaged", "Last"])
        XCTAssertEqual(engine.failureRun, PlaybackFailureRun())
    }

    @MainActor func testAQueueWithNothingToPlayStopsWhereItBeganEvenOnRepeat() async throws {
        engine.cycleRepeatMode()
        XCTAssertEqual(engine.repeatMode, .all)
        engine.play([track("One"), track("Two"), track("Three")], startingAt: 1)
        await wait { !self.engine.isPlaying && self.host.failures.count == 3 }
        await settle()

        XCTAssertEqual(host.failures, ["Two 1", "Three 2", "One 3"])
        XCTAssertEqual(engine.currentIndex, 1)
        XCTAssertFalse(engine.isPlaying)
    }

    @MainActor func testASongThatFailsUnderAnotherAppsSoundWaitsForItsTurn() async throws {
        engine.play([try song("Playing"), try song("Next")], startingAt: 0)
        await wait { self.engine.currentTime > 0.5 }
        engine.interruptionBegan()
        let place = engine.currentTime
        engine.handleItemFailed(try XCTUnwrap(engine.playingItem), error: URLError(.networkConnectionLost))
        await settle()

        XCTAssertEqual(engine.currentIndex, 0)
        XCTAssertFalse(engine.isPlaying)
        XCTAssertEqual(host.failures, [])

        XCTAssertTrue(engine.resumeAfterInterruption())
        await wait { self.engine.isPlaying && self.engine.currentTime > place + 0.3 }
        XCTAssertEqual(engine.currentIndex, 0)
        XCTAssertGreaterThan(engine.currentTime, place)
    }

    @MainActor func testTheSystemRestartingItsMediaServicesDoesNotCostTheSong() async throws {
        engine.play([try song("Playing"), try song("Next")], startingAt: 0)
        await wait { self.engine.currentTime > 0.5 }
        engine.handleItemFailed(try XCTUnwrap(engine.playingItem), error: AVError(.mediaServicesWereReset))
        let place = engine.currentTime
        engine.handleMediaServicesReset()
        await wait { !self.engine.isPlaying }

        XCTAssertEqual(engine.currentIndex, 0)
        XCTAssertEqual(engine.lastKnownPlaybackPosition, place, accuracy: 0.1)
        XCTAssertEqual(host.failures, [])
    }

    @MainActor func testNextAtTheEndOfTheQueueLeavesNothingWaitingToPlay() async throws {
        engine.play([try song("Only")], startingAt: 0)
        await wait { self.engine.currentTime > 0.2 }
        engine.nextTrack()

        XCTAssertFalse(engine.isPlaying)
        XCTAssertFalse(engine.wantsToPlay)
    }

    @MainActor func testMovingAFailedSongWhilePausedMovesWhereItPlaysFrom() async throws {
        let failed = track("Failed", duration: 100)
        engine.setQueueForExercise([failed], currentIndex: 0)
        engine.rebuildPlayerPaused(at: 10)
        await wait { self.engine.playingItemHasFailed }
        engine.seek(to: 60)

        XCTAssertEqual(engine.currentTime, 60)
    }

    @MainActor private func settle() async {
        await wait { self.engine.playingItemHasFailed }
        try? await Task.sleep(for: .milliseconds(400))
    }

    @MainActor private func wait(_ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(8)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
    }

    /// Four seconds of silence.
    @MainActor private func song(_ title: String) throws -> Track {
        let song = track(title, duration: 4)
        let rate = 8_000, bytes = rate * 2 * 4
        var file = Data("RIFF".utf8)
        file.append(littleEndian: UInt32(36 + bytes))
        file.append(Data("WAVEfmt ".utf8))
        file.append(littleEndian: UInt32(16))
        file.append(littleEndian: UInt16(1))
        file.append(littleEndian: UInt16(1))
        file.append(littleEndian: UInt32(rate))
        file.append(littleEndian: UInt32(rate * 2))
        file.append(littleEndian: UInt16(2))
        file.append(littleEndian: UInt16(16))
        file.append(Data("data".utf8))
        file.append(littleEndian: UInt32(bytes))
        file.append(Data(count: bytes))
        try file.write(to: song.fileURL)
        return song
    }

    @MainActor private func damagedSong(_ title: String) throws -> Track {
        let song = track(title)
        try Data(repeating: 0x5A, count: 40_000).write(to: song.fileURL)
        return song
    }

    /// A song of the library whose file is not there unless a test writes one.
    @MainActor private func track(_ title: String, duration: TimeInterval = 100, url: URL? = nil) -> Track {
        Track(
            fileURL: url ?? folder.appendingPathComponent("\(title).wav"), title: title, artist: "Artist", albumTitle: "Album",
            albumArtist: nil, trackNumber: 1, duration: duration, artwork: nil, dbID: nil
        )
    }

    private final class RecordingHost: PlaybackEngineHost {
        let libraryRoot: URL
        var started: [String] = []
        var failures: [String] = []

        init(libraryRoot: URL) { self.libraryRoot = libraryRoot }

        func isPlaybackGated() -> Bool { false }
        func attachEqualizer(to item: AVPlayerItem, for track: Track) {}
        func remoteAsset(for track: Track) -> AVURLAsset { AVURLAsset(url: libraryRoot.appendingPathComponent("unreachable.flac")) }
        func activateAudioSession() -> Bool { true }
        var interruptionResume: InterruptionResume { .standard }
        func interruptionDidBegin() {}
        func playFeedback(_ kind: PlaybackFeedbackKind) {}
        func playbackStateDidUpdate() {}
        func trackDidStart(_ track: Track) { started.append(track.title) }
        func trackWillBeSkipped() {}
        func trackDidFinishNaturally() {}
        func playbackDidProgress() {}
        func artworkIsNeeded(for track: Track) {}
        func restoredTrack(from record: TrackRecord, artworkByAlbum: inout [String: PlatformImage?]) -> Track {
            Track.from(record: record, artwork: nil)
        }
        func libraryTracks() -> [Track] { [] }
        func songCouldNotPlay(_ track: Track, inARow count: Int) { failures.append("\(track.title) \(count)") }
    }
}

private extension Data {

    mutating func append<Value: FixedWidthInteger>(littleEndian value: Value) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
