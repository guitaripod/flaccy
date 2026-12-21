import FlaccyCore
import UIKit
import XCTest
@testable import FlaccyEngine
@testable import flaccy

/// Now Playing over a song whose album has no cover. The answer "there is none" used to draw the state again, which asked
/// again, for as long as the song played.
nonisolated final class NowPlayingArtworkTests: XCTestCase {

    @MainActor private var covers: CoverSource!
    @MainActor private var model: NowPlayingViewModel!
    @MainActor private var queue: (tracks: [Track], index: Int)!

    @MainActor override func setUp() async throws {
        let player = AudioPlayer.local
        queue = (player.queue, player.currentIndex)
        let track = Track(
            fileURL: URL(fileURLWithPath: "/tmp/no-cover.flac"), title: "T", artist: "A", albumTitle: "B", albumArtist: nil,
            trackNumber: 1, duration: 10, artwork: nil, dbID: nil
        )
        player.engine.setQueueForExercise([track], currentIndex: 0)
        covers = CoverSource()
        model = NowPlayingViewModel(audioPlayer: player, artworkCache: covers)
    }

    @MainActor override func tearDown() async throws {
        AudioPlayer.local.engine.setQueueForExercise(queue.tracks, currentIndex: queue.index)
        model = nil
    }

    @MainActor func testASongWithoutACoverAsksForItOnce() async {
        await redraw(times: 20)

        XCTAssertEqual(covers.asked, 1)
    }

    @MainActor func testACoverThatChangesIsAskedForAgain() async {
        await redraw(times: 2)
        NotificationCenter.default.post(name: AlbumArtworkCache.didChangeNotification, object: nil)
        await redraw(times: 2)

        XCTAssertEqual(covers.asked, 2)
    }

    @MainActor private func redraw(times: Int) async {
        for _ in 0..<times {
            _ = model.currentState
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// A library in which no album has a cover; it answers on a later turn, as the real cache does.
@MainActor private final class CoverSource: NowPlayingArtworkSource {
    private(set) var asked = 0

    func artwork(forAlbum title: String, artist: String) -> UIImage? { nil }
    func thumbnail(forAlbum title: String, artist: String) -> UIImage? { nil }

    func loadArtwork(forAlbum title: String, artist: String, completion: @escaping (UIImage?) -> Void) {
        asked += 1
        DispatchQueue.main.async { completion(nil) }
    }
}
