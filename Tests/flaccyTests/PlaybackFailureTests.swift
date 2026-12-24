import AVFoundation
import FlaccyCore
import XCTest
@testable import FlaccyEngine
@testable import flaccy

/// Songs that cannot play, with real files and a real player: a damaged song is left for the next one, a queue without a
/// playable song stops instead of going round, and nothing ever starts by itself while the music is paused or another
/// app has the sound. A queue that moves here from another device gets no similar songs before the rest of it is in.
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

    @MainActor func testPreviousOnASongThatFailedGoesToItsStartAndThenToTheOneBefore() async throws {
        engine.setQueueForExercise([try song("Before"), track("Gone")], currentIndex: 1)
        engine.rebuildPlayerPaused(at: 42)
        await settle()

        engine.previousTrack()
        XCTAssertEqual(engine.currentTime, 0)
        XCTAssertEqual(engine.currentIndex, 1)

        engine.previousTrack()
        await wait { self.engine.currentIndex == 0 && self.engine.currentTime > 0.2 }
        XCTAssertEqual(host.started, ["Before"])
        XCTAssertEqual(host.failures, [])
    }

    @MainActor func testASongOnAServerIsDamagedOnlyWhenItsBytesAreThere() async throws {
        for suffix in ["flac", "mp3", "m4a", "wav"] {
            let damaged = await error(loading: suffix, sending: Data(repeating: 0x5A, count: 40_000))
            XCTAssertTrue(PlaybackFailure.isInTheMusic(damaged), "\(suffix): \(String(describing: damaged))")
            let silent = await error(loading: suffix, sending: nil)
            XCTAssertNotNil(silent)
            XCTAssertFalse(PlaybackFailure.isInTheMusic(silent), "\(suffix): \(String(describing: silent))")
        }
        XCTAssertFalse(PlaybackFailure.isInTheMusic(URLError(.networkConnectionLost)))
        XCTAssertFalse(PlaybackFailure.isInTheMusic(nil))
    }

    /// The pairs a player gave for a FLAC with a hole in it, an AAC file whose sound breaks off, an MP3 that is a web
    /// page, a file that is gone and a server out of reach.
    @MainActor func testAnUnknownFailureIsTheMusicsOnlyWhenTheAudioToolboxSaysSo() {
        func failure(_ code: AVError.Code, _ domain: String, _ status: Int) -> AVError {
            AVError(code, userInfo: [NSUnderlyingErrorKey: NSError(domain: domain, code: status)])
        }
        XCTAssertTrue(PlaybackFailure.isInTheMusic(failure(.unknown, NSOSStatusErrorDomain, -108)))
        XCTAssertTrue(PlaybackFailure.isInTheMusic(failure(.decodeFailed, NSOSStatusErrorDomain, 1_650_549_857)))
        XCTAssertTrue(PlaybackFailure.isInTheMusic(failure(.failedToLoadMediaData, NSOSStatusErrorDomain, -12_873)))
        XCTAssertFalse(PlaybackFailure.isInTheMusic(failure(.unknown, NSOSStatusErrorDomain, -17_913)))
        XCTAssertFalse(PlaybackFailure.isInTheMusic(failure(.unknown, NSPOSIXErrorDomain, 1)))
        XCTAssertFalse(PlaybackFailure.isInTheMusic(AVError(.unknown)))
    }

    /// What a player says about a streamed song whose server sends `bytes`, or for nil does not answer.
    @MainActor private func error(loading suffix: String, sending bytes: Data?) async -> (any Error)? {
        let loader = ScriptedLoader(type: RemoteAudioType.identifier(forSuffix: suffix), bytes: bytes)
        let asset = AVURLAsset(url: RemoteTrackPath(serverID: "server", songID: "one").assetURL)
        asset.resourceLoader.setDelegate(loader, queue: .main)
        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: item)
        player.play()
        await wait { item.status == .failed }
        return withExtendedLifetime(loader) { item.error }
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

    @MainActor func testSimilarSongsWaitForTheRestOfAMovedQueue() async throws {
        let first = try song("First"), second = try song("Second"), similar = try song("Similar")
        let autoplayed = engine.autoplaySimilarWhenQueueEnds
        engine.autoplaySimilarWhenQueueEnds = true
        defer { engine.autoplaySimilarWhenQueueEnds = autoplayed }
        engine.continuationBuilder = { _ in [similar] }

        try engine.adoptQueue(
            [first], startingAt: 0, position: 0, play: true, shuffle: false, repeatMode: .off, context: nil, restFollows: true
        )
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(engine.queue.map(\.title), ["First"], "nothing slips in before the rest")

        engine.appendAdopted([second], isLast: true)
        XCTAssertEqual(engine.queue.map(\.title), ["First", "Second"])
        await wait { self.engine.queue.count == 3 }
        XCTAssertEqual(engine.queue.map(\.title), ["First", "Second", "Similar"], "similar songs follow the whole queue")
    }

    @MainActor func testAMovedQueueSaysWhereItsSongStood() throws {
        try engine.adoptQueue(
            [try song("Moved")], startingAt: 0, position: 3, play: false, shuffle: false, repeatMode: .off, context: nil
        )
        XCTAssertEqual(host.started, [])
        try engine.adoptQueue(
            [try song("Carried On")], startingAt: 0, position: 2, play: true, shuffle: false, repeatMode: .off, context: nil
        )
        XCTAssertEqual(host.putBack, ["Moved 3", "Carried On 2"])
        XCTAssertEqual(host.lastWord, "Carried On 2", "the start of the song comes first, since it forgets where it stood")
    }

    @MainActor func testAPlaylistTakenUpWhereItWasLeftSaysWhereItsSongStood() throws {
        engine.play([try song("First"), try song("Second")], startingAt: 1, offset: 2, context: nil)
        XCTAssertEqual(host.started, ["Second"])
        XCTAssertEqual(host.lastWord, "Second 2")
    }

    @MainActor func testASongThatFailedAfterItWasHeardSaysWhereItStood() async throws {
        engine.setQueueForExercise([track("Gone")], currentIndex: 0)
        engine.rebuildPlayerPaused(at: 60)
        await settle()
        engine.togglePlayPause()
        await wait { !self.host.putBack.isEmpty }
        XCTAssertEqual(host.putBack, ["Gone 60"])
        XCTAssertFalse(engine.isPlaying)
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
        var putBack: [String] = []
        var failures: [String] = []
        /// What the engine said last of a song that starts or goes on.
        var lastWord = ""

        init(libraryRoot: URL) { self.libraryRoot = libraryRoot }

        func isPlaybackGated() -> Bool { false }
        func attachEqualizer(to item: AVPlayerItem, for track: Track) {}
        func remoteAsset(for track: Track) -> AVURLAsset { AVURLAsset(url: libraryRoot.appendingPathComponent("unreachable.flac")) }
        func activateAudioSession() -> Bool { true }
        var interruptionResume: InterruptionResume { .standard }
        func interruptionDidBegin() {}
        func playFeedback(_ kind: PlaybackFeedbackKind) {}
        func playbackStateDidUpdate() {}
        func trackDidStart(_ track: Track) {
            started.append(track.title)
            lastWord = track.title
        }
        func trackWasPutBack(_ track: Track, at position: TimeInterval) {
            lastWord = "\(track.title) \(Int(position))"
            putBack.append(lastWord)
        }
        func trackWillBeSkipped() {}
        func trackDidFinishNaturally() {}
        func playbackDidProgress() {}
        func artworkIsNeeded(for track: Track) {}
        func restoredTrack(from record: TrackRecord, artworkByAlbum: inout [String: PlatformImage?]) -> Track {
            Track.from(record: record, artwork: nil)
        }
        func libraryTracks() -> [Track] { [] }
        func songCouldNotPlay(_ track: Track, inARow count: Int, error: (any Error)?) { failures.append("\(track.title) \(count)") }
    }

    /// Answers a player's requests like a server that has `bytes` for a song, or for nil like one out of reach.
    private final class ScriptedLoader: NSObject, AVAssetResourceLoaderDelegate {
        private let type: String
        private let bytes: Data?

        init(type: String, bytes: Data?) {
            self.type = type
            self.bytes = bytes
        }

        func resourceLoader(
            _ resourceLoader: AVAssetResourceLoader,
            shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
        ) -> Bool {
            guard let bytes else {
                loadingRequest.finishLoading(with: RemoteFailure.unreachable(host: "server"))
                return true
            }
            loadingRequest.contentInformationRequest?.contentType = type
            loadingRequest.contentInformationRequest?.contentLength = Int64(bytes.count)
            loadingRequest.contentInformationRequest?.isByteRangeAccessSupported = true
            if let request = loadingRequest.dataRequest {
                let start = min(Int(request.requestedOffset), bytes.count)
                let end = request.requestsAllDataToEndOfResource ? bytes.count : min(start + request.requestedLength, bytes.count)
                request.respond(with: bytes[start..<end])
            }
            loadingRequest.finishLoading()
            return true
        }
    }
}

private extension Data {

    mutating func append<Value: FixedWidthInteger>(littleEndian value: Value) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
