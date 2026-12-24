import FlaccyCore
import Foundation
import GRDB
import XCTest

@testable import FlaccyEngine

/// Mirrors `linux/library/tests/server_sync/chosen_covers.rs`.
final class ChosenCoverSyncTests: XCTestCase {

    private let album = AlbumCoverName(title: "Album", artist: "Artist")

    private final class Heard: @unchecked Sendable {
        private let lock = NSLock()
        private var stored = ServerSyncChanges()

        var changes: ServerSyncChanges { lock.withLock { stored } }
        func add(_ new: ServerSyncChanges) { lock.withLock { stored.merge(new) } }
    }

    private func picture(_ mark: UInt8) -> Data {
        Data([0xFF, 0xD8, 0xFF, 0xE0] + [UInt8](repeating: mark, count: 64))
    }

    private func choose(_ device: SyncDevice, _ mark: UInt8, for names: [AlbumCoverName]? = nil) throws {
        try device.database.saveCustomCover(picture(mark), forKeys: (names ?? [album]).map { ($0.title, $0.artist) })
    }

    private func clear(_ device: SyncDevice) throws {
        try device.database.clearCustomCover(forKeys: [(album.title, album.artist)])
    }

    private func cover(_ device: SyncDevice, _ name: AlbumCoverName? = nil) throws -> Data? {
        let name = name ?? album
        return try device.read {
            try Data.fetchOne(
                $0, sql: "SELECT customCoverData FROM albumInfo WHERE title = ? AND artist = ? AND customCoverData IS NOT NULL",
                arguments: [name.title, name.artist])
        }
    }

    private func settle(_ devices: SyncDevice..., file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<2 {
            for device in devices { assertUpToDate(await device.settle(), file: file, line: line) }
        }
    }

    private func pair(_ server: FakeFlaccyServer) async throws -> (SyncDevice, SyncDevice) {
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        try first.addTrack("Song")
        try second.addTrack("Song", path: "elsewhere/song.flac")
        server.newCode("SECOND")
        _ = try await first.connect()
        _ = try await second.connect(code: "SECOND")
        await settle(first, second)
        return (first, second)
    }

    func testACoverChosenForAnAlbumShowsOnTheOtherDeviceWhichCanChangeItAndTakeItAway() async throws {
        let server = FakeFlaccyServer()
        let (first, second) = try await pair(server)
        let heard = Heard()
        await second.engine.setChangeHandler { heard.add($0) }
        try choose(first, 1)
        await settle(first, second)
        XCTAssertEqual(try cover(second), picture(1))
        XCTAssertTrue(heard.changes.albumCovers.contains(album), "the screens are told what to repaint")
        XCTAssertTrue(try second.pendingNames().isEmpty, "a fetched cover is not sent back")
        XCTAssertEqual(server.callCount("blob"), 1, "only the device without the picture asks for it, once")

        try choose(second, 2)
        await settle(second, first)
        XCTAssertEqual(try cover(first), picture(2))

        try clear(first)
        await settle(first, second)
        XCTAssertNil(try cover(second))
        XCTAssertNil(try cover(first))
    }

    func testCoversChosenBeforeLinkingAreOfferedAndTheOneAlreadyOnTheServerWins() async throws {
        let server = FakeFlaccyServer()
        let other = AlbumCoverName(title: "Other", artist: "Artist")
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        for device in [first, second] {
            try device.addTrack("Song")
            try device.addTrack("Else", album: "Other")
        }
        try choose(first, 1)
        try choose(second, 2)
        try choose(second, 3, for: [other])
        server.newCode("SECOND")
        _ = try await first.connect()
        await settle(first)
        _ = try await second.connect(code: "SECOND")
        await settle(second, first)
        for device in [first, second] {
            XCTAssertEqual(try cover(device), picture(1))
            XCTAssertEqual(try cover(device, other), picture(3))
        }
    }

    func testCoversWaitForAServerThatKeepsThem() async throws {
        let server = FakeFlaccyServer()
        server.features = ["sync", "live"]
        let (first, second) = try await pair(server)
        try choose(first, 1)
        await settle(first, second)
        XCTAssertNil(try cover(second))
        XCTAssertTrue(server.snapshot().blobs.isEmpty, "nothing is sent that the server would throw away")

        server.features.append("album.covers")
        await settle(first, second)
        XCTAssertEqual(try cover(second), picture(1))
    }

    func testACoverReachesAnAlbumThatArrivesLaterAndEveryPerformerOnIt() async throws {
        let server = FakeFlaccyServer()
        let guest = AlbumCoverName(title: "Album", artist: "Somebody Else")
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        try first.addTrack("Song")
        try first.addTrack("Guest", artist: guest.artist)
        server.newCode("SECOND")
        _ = try await first.connect()
        _ = try await second.connect(code: "SECOND")
        await settle(first)
        try choose(first, 1, for: [album, guest])
        await settle(first, second)
        XCTAssertNil(try cover(second))
        XCTAssertEqual(server.callCount("blob"), 0, "no picture is fetched for music that is not here")

        try second.addTrack("Song")
        await second.engine.resolveGhosts()
        await settle(second)
        XCTAssertEqual(try cover(second), picture(1))
        let heard = Heard()
        await second.engine.setChangeHandler { heard.add($0) }
        try second.addTrack("Guest", artist: guest.artist)
        await second.engine.resolveGhosts()
        XCTAssertTrue(heard.changes.albumCovers.contains(guest))
        XCTAssertEqual(try cover(second, guest), picture(1))
    }

    func testAPictureTheServerWillNotTakeStaysOnTheDeviceThatChoseIt() async throws {
        let server = FakeFlaccyServer()
        let (first, second) = try await pair(server)
        let list = try XCTUnwrap(first.database.createPlaylist(name: "Covered").id)
        await settle(first, second)
        server.refuseBlobs = true
        server.refusedNames = ["playlist.setCover"]
        try choose(first, 1)
        try first.database.savePlaylistCover(picture(2), id: list)
        await settle(first, second)
        XCTAssertEqual(try cover(first), picture(1))
        XCTAssertEqual(try first.database.playlistCover(id: list), picture(2))
        XCTAssertNil(try cover(second))

        server.refuseBlobs = false
        server.refusedNames = []
        try choose(second, 3)
        await settle(second, first)
        XCTAssertEqual(try cover(first), picture(3), "a later choice still arrives")
    }

    func testAPictureTheServerLostHoldsUpNothingElse() async throws {
        let server = FakeFlaccyServer()
        let (first, second) = try await pair(server)
        let list = try XCTUnwrap(first.database.createPlaylist(name: "Covered").id)
        try choose(first, 1)
        try first.database.savePlaylistCover(picture(2), id: list)
        await settle(first)
        server.locked { server.state.blobs[SyncMaterializer.hexDigest(picture(1))] = nil }
        await settle(second)
        XCTAssertNil(try cover(second))
        XCTAssertEqual(try second.database.playlistCover(id: second.playlistID("Covered")), picture(2))
        XCTAssertEqual(server.callCount("blob"), 2, "a missing picture is not asked for every round")
    }

    func testAPlaylistCoverChosenBeforeLinkingReachesTheOtherDeviceAndStaysOnThisOne() async throws {
        let server = FakeFlaccyServer()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let list = try XCTUnwrap(first.database.createPlaylist(name: "Covered").id)
        try first.database.savePlaylistCover(picture(1), id: list)
        server.newCode("SECOND")
        _ = try await first.connect()
        _ = try await second.connect(code: "SECOND")
        await settle(first, second)
        XCTAssertEqual(try first.database.playlistCover(id: list), picture(1))
        XCTAssertEqual(try second.database.playlistCover(id: second.playlistID("Covered")), picture(1))
    }

    func testARestoredServerGetsTheChoiceAndItsPictureBackAndLeavingKeepsTheCover() async throws {
        let server = FakeFlaccyServer()
        let (first, second) = try await pair(server)
        let before = server.snapshot()
        try choose(first, 1)
        await settle(first, second)
        server.restore(before, newIncarnation: true)
        await settle(first, second)
        XCTAssertEqual(server.snapshot().blobs.count, 1)
        XCTAssertEqual(try cover(second), picture(1))
        try await first.engine.disconnect()
        XCTAssertEqual(try cover(first), picture(1))
    }
}
