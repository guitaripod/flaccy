import FlaccyCore
import Foundation
import XCTest

@testable import FlaccyEngine

/// A playlist's place follows the playlist: the song, the second and the
/// device travel through Flaccy Server, and a device with no server still
/// remembers its own.
final class PlaylistPlayheadSyncTests: XCTestCase {

    private func pair(_ titles: [String]) async throws -> (SyncDevice, SyncDevice, [TrackRecord]) {
        let server = FakeFlaccyServer()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        server.newCode("SECOND")
        let songs = try titles.map { try first.addTrack($0) }
        for title in titles { try second.addTrack(title) }
        _ = try await first.connect()
        _ = try await second.connect(code: "SECOND")
        return (first, second, songs)
    }

    func testAPlaylistCarriesItsPlaceToTheOtherDevice() async throws {
        let (first, second, songs) = try await pair(["A", "B", "C"])
        let playlist = try XCTUnwrap(first.database.createPlaylist(name: "Mix", trackFileURLs: songs.map(\.fileURL)).id)
        assertUpToDate(await first.settle())
        assertUpToDate(await second.settle())

        let head = try XCTUnwrap(first.database.recordPlaylistPlayhead(
            playlistId: playlist, trackFileURL: songs[1].fileURL, offsetSeconds: 42.5, playing: true, device: "iPhone Air"
        ))
        XCTAssertEqual(head.index, 1)
        XCTAssertEqual(head.offsetMs, 42_500)
        XCTAssertEqual(try first.database.playlistPlayhead(playlistId: playlist), head)
        XCTAssertTrue(try first.pendingNames().contains("scalar.set"))

        assertUpToDate(await first.settle())
        assertUpToDate(await second.settle())
        let other = try XCTUnwrap(second.database.playlistPlayhead(playlistId: second.playlistID("Mix")))
        XCTAssertEqual(other.songKey, head.songKey)
        XCTAssertEqual(other.index, 1)
        XCTAssertEqual(other.offsetMs, 42_500)
        XCTAssertEqual(other.state, .playing)
        XCTAssertEqual(other.device, "iPhone Air")
        XCTAssertEqual(other.updatedAt, head.updatedAt)
    }

    func testTheLatestPlaceWinsWhenBothDevicesPlayIt() async throws {
        let (first, second, songs) = try await pair(["A", "B", "C"])
        let firstPlaylist = try XCTUnwrap(first.database.createPlaylist(name: "Mix", trackFileURLs: songs.map(\.fileURL)).id)
        assertUpToDate(await first.settle())
        assertUpToDate(await second.settle())
        let secondPlaylist = try second.playlistID("Mix")

        try first.database.recordPlaylistPlayhead(
            playlistId: firstPlaylist, trackFileURL: songs[0].fileURL, offsetSeconds: 10, playing: true, device: "iPhone Air"
        )
        assertUpToDate(await first.settle())
        assertUpToDate(await second.settle())
        try second.database.recordPlaylistPlayhead(
            playlistId: secondPlaylist, trackFileURL: songs[2].fileURL, offsetSeconds: 20, playing: false, device: "Mac"
        )
        assertUpToDate(await second.settle())
        assertUpToDate(await first.settle())

        let pulled = try XCTUnwrap(first.database.playlistPlayhead(playlistId: firstPlaylist))
        XCTAssertEqual(pulled.index, 2)
        XCTAssertEqual(pulled.offsetMs, 20_000)
        XCTAssertEqual(pulled.state, .paused)
        XCTAssertEqual(pulled.device, "Mac")
    }

    func testAPlaylistKeepsItsPlaceWithNoServerAtAll() throws {
        let device = try makeDevice(FakeFlaccyServer())
        let songs = try ["A", "B"].map { try device.addTrack($0) }
        let playlist = try XCTUnwrap(device.database.createPlaylist(name: "Mix", trackFileURLs: songs.map(\.fileURL)).id)
        let head = try XCTUnwrap(device.database.recordPlaylistPlayhead(
            playlistId: playlist, trackFileURL: songs[0].fileURL, offsetSeconds: 3, playing: false, device: "iPad"
        ))
        XCTAssertEqual(head.offsetMs, 3_000)
        XCTAssertEqual(try device.database.playlistPlayhead(playlistId: playlist), head)
        XCTAssertTrue(try device.pendingNames().isEmpty)
    }

    func testDeletingAPlaylistForgetsItsPlace() throws {
        let device = try makeDevice(FakeFlaccyServer())
        let songs = try ["A"].map { try device.addTrack($0) }
        let playlist = try XCTUnwrap(device.database.createPlaylist(name: "Mix", trackFileURLs: songs.map(\.fileURL)).id)
        try device.database.recordPlaylistPlayhead(
            playlistId: playlist, trackFileURL: songs[0].fileURL, offsetSeconds: 3, playing: true, device: "iPad"
        )
        try device.database.deletePlaylist(id: playlist)
        XCTAssertNil(try device.database.playlistPlayhead(playlistId: playlist))
    }

    func testTheResumePlanFindsTheSongInANewQueue() throws {
        let songs = ["A", "B", "C"].map { title in
            Track(
                fileURL: URL(fileURLWithPath: "/tmp/\(title).flac"), title: title, artist: "Artist", albumTitle: "Album",
                albumArtist: nil, trackNumber: 1, duration: 200, artwork: nil, dbID: nil
            )
        }
        let keys = try songs.map { try ServerSongIdentity.songKey(title: $0.title, artist: $0.artist) }
        let head = PlaylistPlayhead(
            entry: nil, songKey: keys[1], index: 0, offsetMs: 61_000, state: .playing, device: "iPhone Air",
            updatedAt: 1_000_000
        )
        let plan = try XCTUnwrap(PlaylistResume.plan(head: head, tracks: [songs[2], songs[1], songs[0]]))
        XCTAssertEqual(plan.index, 1)
        XCTAssertEqual(plan.offset, 61)

        let unknown = PlaylistPlayhead(
            entry: nil, songKey: String(repeating: "f", count: 32), index: 2, offsetMs: 61_000,
            state: .paused, device: "iPhone Air", updatedAt: 1_000_000
        )
        let fallback = try XCTUnwrap(PlaylistResume.plan(head: unknown, tracks: [songs[0], songs[1]]))
        XCTAssertEqual(fallback.index, 1)
        XCTAssertEqual(fallback.offset, 0)
    }
}
