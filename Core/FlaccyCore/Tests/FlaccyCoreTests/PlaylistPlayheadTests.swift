import XCTest

@testable import FlaccyCore

final class PlaylistPlayheadTests: XCTestCase {

    private let song = String(repeating: "a", count: 32)
    private let other = String(repeating: "b", count: 32)

    private func playhead(
        entry: String? = "entry-1", songKey: String? = nil, index: Int = 2,
        offsetMs: Int = 61_000, state: PlaylistPlayhead.State = .playing,
        device: String = "iPhone Air", updatedAt: Int64 = 1_000_000
    ) -> PlaylistPlayhead {
        PlaylistPlayhead(
            entry: entry, songKey: songKey ?? song, index: index, offsetMs: offsetMs,
            state: state, device: device, updatedAt: updatedAt
        )
    }

    func testAWellFormedPlayheadIsValid() {
        XCTAssertTrue(playhead().isValid)
        XCTAssertTrue(playhead(entry: nil).isValid)
        XCTAssertTrue(playhead(songKey: other, index: 0, offsetMs: 0, state: .paused).isValid)
    }

    func testImpossiblePlayheadsAreRefused() {
        XCTAssertFalse(playhead(songKey: "not-a-key").isValid)
        XCTAssertFalse(playhead(songKey: String(repeating: "A", count: 32)).isValid)
        XCTAssertFalse(playhead(index: -1).isValid)
        XCTAssertFalse(playhead(index: PlaylistPlayhead.maximumIndex).isValid)
        XCTAssertFalse(playhead(offsetMs: -1).isValid)
        XCTAssertFalse(playhead(offsetMs: PlaylistPlayhead.maximumOffsetMs + 1).isValid)
        XCTAssertFalse(playhead(device: "   ").isValid)
        XCTAssertFalse(playhead(device: String(repeating: "d", count: 81)).isValid)
        XCTAssertFalse(playhead(entry: String(repeating: "e", count: 65)).isValid)
        XCTAssertFalse(playhead(updatedAt: 0).isValid)
    }

    func testTheNamedEntryWinsOverTheSongAndThePlace() {
        let current = playhead(entry: "entry-3", songKey: other, index: 1)
        let index = current.resumeIndex(
            songKeys: [song, song, other], entryIDs: ["entry-1", "entry-2", "entry-3"]
        )
        XCTAssertEqual(index, 2)
    }

    func testTheSongFindsItsNewPlaceWhenTheEntryIdsWereReplaced() {
        let current = playhead(entry: "old-entry", songKey: other, index: 0)
        let index = current.resumeIndex(songKeys: [song, other], entryIDs: ["new-1", "new-2"])
        XCTAssertEqual(index, 1)
    }

    func testThePlaceIsClampedWhenThePlaylistGotShorter() {
        let current = playhead(entry: "gone", songKey: other, index: 9)
        let index = current.resumeIndex(songKeys: [song, song])
        XCTAssertEqual(index, 1)
        XCTAssertNil(current.resumeIndex(songKeys: []))
    }

    func testTheOffsetAppliesOnlyToTheSongNamed() {
        XCTAssertEqual(playhead(offsetMs: 61_000).resumeOffsetMs(isSameSong: true, durationMs: 240_000), 61_000)
        XCTAssertEqual(playhead(offsetMs: 61_000).resumeOffsetMs(isSameSong: false, durationMs: 240_000), 0)
    }

    func testAHeadNearTheEndLeavesThreeSecondsToHear() {
        XCTAssertEqual(playhead(offsetMs: 239_000).resumeOffsetMs(isSameSong: true, durationMs: 240_000), 237_000)
        XCTAssertEqual(playhead(offsetMs: 1_000).resumeOffsetMs(isSameSong: true, durationMs: 1_000), 0)
    }

    func testPlayingNowIsRecentAndSaysSo() {
        let now: Int64 = 5_000_000
        XCTAssertTrue(playhead(state: .playing, updatedAt: now - 119_000).isPlayingNow(nowMs: now))
        XCTAssertFalse(playhead(state: .playing, updatedAt: now - 121_000).isPlayingNow(nowMs: now))
        XCTAssertFalse(playhead(state: .paused, updatedAt: now - 1_000).isPlayingNow(nowMs: now))
        XCTAssertTrue(playhead(state: .playing, updatedAt: now + 30_000).isPlayingNow(nowMs: now))
        XCTAssertFalse(playhead(state: .playing, updatedAt: now + 61_000).isPlayingNow(nowMs: now))
    }

    func testTheScalarKeyNamesThePlaylist() {
        XCTAssertEqual(PlaylistPlayhead.scalarKey(playlistSyncID: "pl-1"), "pref/playlist/pl-1")
        XCTAssertTrue(ServerScalarRules.isValidKey(PlaylistPlayhead.scalarKey(playlistSyncID: "pl-1")))
    }

    func testAPlayheadSurvivesTheServerDocument() throws {
        let original = playhead()
        let document = try XCTUnwrap(original.json)
        XCTAssertTrue(ServerScalarRules.isValid(key: PlaylistPlayhead.scalarKey(playlistSyncID: "pl-1"), value: document))
        XCTAssertEqual(PlaylistPlayhead(document), original)
    }

    func testADocumentThatIsNotAPlayheadIsRefused() {
        XCTAssertNil(PlaylistPlayhead(["song": .string("x")]))
        XCTAssertNil(PlaylistPlayhead(.string("nope")))
        XCTAssertNil(PlaylistPlayhead(.array([])))
    }
}
