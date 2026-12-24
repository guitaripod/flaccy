import FlaccyCore
import XCTest
@testable import FlaccyEngine
@testable import flaccy

/// A song counts as heard once, when it passes its middle or its fourth minute. One that is put back beyond that point, by a
/// launch or by another device, has been counted.
nonisolated final class PlayCountedOnceTests: XCTestCase {

    @MainActor override func tearDown() async throws {
        AudioPlayer.local.hasScrobbled = false
        AudioPlayer.local.trackStartTime = nil
    }

    @MainActor func testASongPutBackBeyondThePointThatMakesAPlayIsNotCountedAgain() {
        let song = Self.song(seconds: 326)
        AudioPlayer.local.trackWasPutBack(song, at: 284)
        XCTAssertTrue(AudioPlayer.local.hasScrobbled)
        AudioPlayer.local.trackWasPutBack(song, at: 163)
        XCTAssertTrue(AudioPlayer.local.hasScrobbled, "its middle is the point itself")
    }

    @MainActor func testASongPutBackBeforeThatPointStillCounts() {
        let song = Self.song(seconds: 326)
        AudioPlayer.local.hasScrobbled = true
        AudioPlayer.local.trackStartTime = Date(timeIntervalSince1970: 1_798_000_000)
        AudioPlayer.local.trackWasPutBack(song, at: 100)
        XCTAssertFalse(AudioPlayer.local.hasScrobbled, "the song before it was counted, this one was not")
        XCTAssertNil(AudioPlayer.local.trackStartTime, "while it waits its play has not begun")
    }

    @MainActor func testALongSongIsCountedAtItsFourthMinute() {
        let set = Self.song(seconds: 3_600)
        AudioPlayer.local.trackWasPutBack(set, at: 239)
        XCTAssertFalse(AudioPlayer.local.hasScrobbled)
        AudioPlayer.local.trackWasPutBack(set, at: 240)
        XCTAssertTrue(AudioPlayer.local.hasScrobbled)
    }

    private static func song(seconds: TimeInterval) -> Track {
        Track(
            fileURL: URL(fileURLWithPath: "/songs/one.flac"), title: "One", artist: "Artist", albumTitle: "Album",
            albumArtist: nil, trackNumber: 1, duration: seconds, artwork: nil, dbID: nil
        )
    }
}
