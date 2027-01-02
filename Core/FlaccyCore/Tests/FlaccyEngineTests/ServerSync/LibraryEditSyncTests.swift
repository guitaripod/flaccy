import FlaccyCore
import Foundation
import GRDB
import XCTest

@testable import FlaccyEngine

final class LibraryEditSyncTests: XCTestCase {

    private func values(_ title: String, track: Int = 1) -> TrackInfoValues {
        TrackInfoValues(title: title, artist: "Artist", albumTitle: "Album", albumArtist: nil, trackNumber: track, discNumber: nil)
    }

    private func title(_ device: SyncDevice, path: String) throws -> String? {
        try device.read { try String.fetchOne($0, sql: "SELECT title FROM tracks WHERE fileURL = ?", arguments: [path]) }
    }

    private func id(_ record: TrackRecord) throws -> Int64 {
        try XCTUnwrap(record.id)
    }

    func testAGetInfoEditFollowsTheSongToTheOtherDeviceAndARevertThereUndoesItHere() async throws {
        let server = FakeFlaccyServer()
        let author = try makeDevice(server)
        let reader = try makeDevice(server)
        server.newCode("SECOND")
        let mine = try author.addTrack("Song")
        let theirs = try reader.addTrack("Song", path: "elsewhere/song.flac")
        _ = try await author.connect()
        _ = try await reader.connect(code: "SECOND")
        assertUpToDate(await author.settle())
        assertUpToDate(await reader.settle())

        try author.database.editTrackInfo(
            trackIDs: [try id(mine)], edit: TrackInfoEdit(fields: [.title, .trackNumber], values: values("Renamed", track: 7))
        )
        XCTAssertTrue(try author.pendingNames().contains("scalar.set"))
        assertUpToDate(await author.settle())
        assertUpToDate(await reader.settle())
        XCTAssertEqual(try title(reader, path: theirs.fileURL), "Renamed")
        let edited = try reader.database.trackInfo(trackIDs: [try id(theirs)]).first
        XCTAssertEqual(edited?.values.trackNumber, 7)
        XCTAssertEqual(edited?.edited, [.title, .trackNumber])
        XCTAssertTrue(try reader.pendingNames().isEmpty, "a synced edit is not sent back")

        try reader.database.editTrackInfo(
            trackIDs: [try id(theirs)], edit: TrackInfoEdit(fields: [.title], values: values("Again"))
        )
        assertUpToDate(await reader.settle())
        assertUpToDate(await author.settle())
        XCTAssertEqual(try title(author, path: mine.fileURL), "Again", "the edited song keeps its tags' key")
        XCTAssertEqual(try author.database.trackInfo(trackIDs: [try id(mine)]).first?.values.trackNumber, 7)

        try reader.database.revertTrackInfo(trackIDs: [try id(theirs)])
        assertUpToDate(await reader.settle())
        assertUpToDate(await author.settle())
        XCTAssertEqual(try title(author, path: mine.fileURL), "Song")
        XCTAssertEqual(try author.database.trackInfo(trackIDs: [try id(mine)]).first?.edited, [])
        XCTAssertEqual(try author.database.trackInfo(trackIDs: [try id(mine)]).first?.values.trackNumber, 1)
    }

    func testEditsMadeBeforeLinkingReachTheServerAndASongAddedLaterTakesTheEdit() async throws {
        let server = FakeFlaccyServer()
        let author = try makeDevice(server)
        let reader = try makeDevice(server)
        server.newCode("SECOND")
        let mine = try author.addTrack("Song")
        try author.database.editTrackInfo(
            trackIDs: [try id(mine)], edit: TrackInfoEdit(fields: [.albumTitle], values: TrackInfoValues(
                title: "", artist: "", albumTitle: "Deluxe", albumArtist: nil, trackNumber: 0, discNumber: nil
            ))
        )
        _ = try await author.connect()
        assertUpToDate(await author.settle())

        _ = try await reader.connect(code: "SECOND")
        assertUpToDate(await reader.settle())
        let later = try reader.addTrack("Song", path: "later/song.flac")
        await reader.engine.resolveGhosts()
        let album = try reader.read { try String.fetchOne($0, sql: "SELECT albumTitle FROM tracks WHERE fileURL = ?", arguments: [later.fileURL]) }
        XCTAssertEqual(album, "Deluxe")
    }

    func testAnAlbumsYearAndGenreReachTheOtherDevice() async throws {
        let server = FakeFlaccyServer()
        let author = try makeDevice(server)
        let reader = try makeDevice(server)
        server.newCode("SECOND")
        let mine = try author.addTrack("Song")
        try reader.addTrack("Song", path: "elsewhere/song.flac")
        _ = try await author.connect()
        _ = try await reader.connect(code: "SECOND")
        try author.database.setAlbumDetails(
            trackIDs: [try id(mine)], displayTitle: "Album", displayArtist: "Artist", year: .some("1999"), genre: .some("Jazz")
        )
        assertUpToDate(await author.settle())
        assertUpToDate(await reader.settle())
        let row = try reader.read { try Row.fetchOne($0, sql: "SELECT year, genre FROM albumInfo WHERE title = 'Album' AND artist = 'Artist'") }
        XCTAssertEqual(row?["year"] as String?, "1999")
        XCTAssertEqual(row?["genre"] as String?, "Jazz")
    }

    /// A year set where nobody knows the genre leaves the genre the other device has, and a genre cleared by hand goes everywhere,
    /// whatever the songs' own tags say.
    func testADetailTravelsWhenItWasSetOrClearedAndNotWhenItIsOnlyUnknown() async throws {
        let server = FakeFlaccyServer()
        let author = try makeDevice(server)
        let reader = try makeDevice(server)
        server.newCode("SECOND")
        let mine = try author.addTrack("Song")
        try reader.addTrack("Song", path: "elsewhere/song.flac")
        try await reader.database.dbQueue.write { try $0.execute(sql: "UPDATE tracks SET taggedYear = '2001', taggedGenre = 'Soul'") }
        _ = try await author.connect()
        _ = try await reader.connect(code: "SECOND")
        func shown(_ device: SyncDevice) throws -> [String?] {
            let info = try device.database.fetchAlbumsWithTracksLightweight().first?.info
            return [info?.year, info?.genre]
        }
        XCTAssertEqual(try shown(reader), ["2001", "Soul"])

        try author.database.setAlbumDetails(
            trackIDs: [try id(mine)], displayTitle: "Album", displayArtist: "Artist", year: .some("1999"), genre: nil
        )
        assertUpToDate(await author.settle())
        assertUpToDate(await reader.settle())
        XCTAssertEqual(try shown(author), ["1999", nil])
        XCTAssertEqual(try shown(reader), ["1999", "Soul"])

        try author.database.setAlbumDetails(
            trackIDs: [try id(mine)], displayTitle: "Album", displayArtist: "Artist", year: nil, genre: .some(nil)
        )
        assertUpToDate(await author.settle())
        assertUpToDate(await reader.settle())
        XCTAssertEqual(try shown(reader), ["1999", nil])
    }

    /// A device on an older version names an album's artist by their lead alone.
    func testAnAlbumsDetailsFindItUnderTheShortNameAnOlderVersionSends() async throws {
        let server = FakeFlaccyServer()
        let author = try makeDevice(server)
        let reader = try makeDevice(server)
        server.newCode("SECOND")
        let mine = try author.addTrack("Song")
        try reader.addTrack("Song", path: "elsewhere/song.flac")
        for device in [author, reader] {
            try await device.database.dbQueue.write {
                try $0.execute(sql: "UPDATE tracks SET artist = 'Simon & Garfunkel', albumTitle = 'Bookends'")
            }
        }
        _ = try await author.connect()
        _ = try await reader.connect(code: "SECOND")
        try author.database.setAlbumDetails(
            trackIDs: [try id(mine)], displayTitle: "Bookends", displayArtist: "Simon", year: .some("1968"), genre: .some(nil)
        )
        assertUpToDate(await author.settle())
        assertUpToDate(await reader.settle())
        let year = try reader.read {
            try String.fetchOne($0, sql: "SELECT year FROM albumInfo WHERE title = 'Bookends' AND artist = 'Simon & Garfunkel'")
        }
        XCTAssertEqual(year, "1968")
    }

    /// Pinned in `linux/library/src/db/album_gains.rs` as well, so both clients file an album's volume under one key.
    func testAnAlbumsVolumeKeyIsTheOneTheLinuxClientMakes() throws {
        let key = try ServerSongIdentity.albumGainKey(title: "Bookends", artist: "Simon & Garfunkel")
        XCTAssertEqual(key, "ea89fc5c2327cd316cb87feec622a6f8")
        XCTAssertEqual(key, try ServerSongIdentity.albumGainKey(title: "bookends", artist: "Simon & Garfunkel feat. Somebody"))
        XCTAssertNotEqual(key, try ServerSongIdentity.albumGainKey(title: "Bookends (Remastered)", artist: "Simon & Garfunkel"))
    }

    func testAnAlbumsVolumeReachesEveryDeviceBeforeAndAfterLinkingAndClearingItDoesToo() async throws {
        let server = FakeFlaccyServer()
        let author = try makeDevice(server)
        let reader = try makeDevice(server)
        server.newCode("SECOND")
        try author.database.setAlbumGain(title: "Early", artist: "Artist", tenths: 15)
        _ = try await author.connect()
        assertUpToDate(await author.settle())
        XCTAssertEqual(try author.database.setAlbumGain(title: "Album", artist: "Artist", tenths: -400), -120)
        assertUpToDate(await author.settle())
        _ = try await reader.connect(code: "SECOND")
        assertUpToDate(await reader.settle())
        let key = try ServerSongIdentity.albumGainKey(title: "Album", artist: "Artist")
        let early = try ServerSongIdentity.albumGainKey(title: "Early", artist: "Artist")
        XCTAssertEqual(try reader.database.albumGains(), [key: -120, early: 15])

        try reader.database.setAlbumGain(title: "album", artist: "Artist feat. Somebody", tenths: 0)
        assertUpToDate(await reader.settle())
        assertUpToDate(await author.settle())
        XCTAssertEqual(try author.database.albumGains(), [early: 15])
    }

    /// A version that did not know album volumes kept them among its synced values; the next one reads them from there.
    func testAnAlbumsVolumePulledByAnOlderVersionIsFoundAfterTheUpdate() async throws {
        let server = FakeFlaccyServer()
        let author = try makeDevice(server)
        let reader = try makeDevice(server)
        server.newCode("SECOND")
        try author.database.setAlbumGain(title: "Album", artist: "Artist", tenths: 25)
        _ = try await author.connect()
        assertUpToDate(await author.settle())
        _ = try await reader.connect(code: "SECOND")
        assertUpToDate(await reader.settle())
        try await reader.database.dbQueue.write { db in
            try db.execute(sql: "DELETE FROM albumGains")
            try db.execute(sql: "UPDATE sync_meta SET value = '2/' || substr(value, 3) WHERE key = 'tracks_signature'")
            _ = try SyncMaterializer.resolveGhosts(db)
        }
        XCTAssertEqual(Array(try reader.database.albumGains().values), [25])
    }

    /// Pinned in `linux/library/src/db/hidden_songs.rs` as well, so both clients file a hidden song under one key.
    func testAHiddenSongsKeyIsTheOneTheLinuxClientMakes() throws {
        let key = try HiddenSongTable.key(of: HiddenSongDocument(title: "Intro", artist: "The xx", album: "xx"))
        XCTAssertEqual(key, "17dbc07385b538a99d9a2997ad36133e")
        XCTAssertEqual(key, try HiddenSongTable.key(of: HiddenSongDocument(title: "intro", artist: "The xx", album: "xx (Deluxe Edition)")))
        XCTAssertNotEqual(key, try HiddenSongTable.key(of: HiddenSongDocument(title: "Intro", artist: "The xx", album: "Coexist")))
    }

    func testAHiddenSongIsHiddenOnEveryDeviceBeforeAndAfterLinkingAndComesBackOnAll() async throws {
        let server = FakeFlaccyServer()
        let author = try makeDevice(server)
        let reader = try makeDevice(server)
        server.newCode("SECOND")
        for title in ["One", "Two", "Three"] {
            try author.addTrack(title)
            try reader.addTrack(title, path: "elsewhere/\(title).flac")
        }
        let paths = Dictionary(uniqueKeysWithValues: try author.database.fetchAllTracks().map { ($0.title, $0.fileURL) })
        let early = try author.database.hideSongs(fileURLs: [try XCTUnwrap(paths["One"])])
        _ = try await author.connect()
        assertUpToDate(await author.settle())
        let late = try author.database.hideSongs(fileURLs: [try XCTUnwrap(paths["Two"])])
        assertUpToDate(await author.settle())
        _ = try await reader.connect(code: "SECOND")
        assertUpToDate(await reader.settle())
        XCTAssertEqual(try reader.database.fetchShownTracks().map(\.title), ["Three"])
        XCTAssertEqual(try reader.database.fetchAllTracks().count, 3)

        XCTAssertEqual(try reader.database.showHiddenSongs(keys: early + late), 2)
        assertUpToDate(await reader.settle())
        assertUpToDate(await author.settle())
        XCTAssertEqual(try author.database.fetchShownTracks().count, 3)
    }

    func testSmartPlaylistsFollowAcrossDevicesAndADeleteRemovesThemEverywhere() async throws {
        let server = FakeFlaccyServer()
        let author = try makeDevice(server)
        let reader = try makeDevice(server)
        server.newCode("SECOND")
        let loved = SmartPlaylistRules(conditions: [SmartCondition(field: .loved, op: .isTrue)])
        let before = try author.database.createSmartPlaylist(name: "Before linking", rules: loved)
        _ = try await author.connect()
        assertUpToDate(await author.settle())
        let made = try author.database.createSmartPlaylist(name: "Loved", rules: loved)
        assertUpToDate(await author.settle())

        _ = try await reader.connect(code: "SECOND")
        assertUpToDate(await reader.settle())
        let arrived = try reader.database.fetchSmartPlaylists()
        XCTAssertEqual(Set(arrived.map(\.name)), ["Before linking", "Loved"])
        XCTAssertEqual(Set(arrived.compactMap(\.syncId)), Set([before.syncId, made.syncId].compactMap { $0 }))
        XCTAssertEqual(arrived.first { $0.name == "Loved" }?.decodedRules, loved)

        let theirs = try XCTUnwrap(arrived.first { $0.name == "Loved" }?.id)
        try reader.database.updateSmartPlaylist(id: theirs, name: "Loved songs", rules: loved)
        assertUpToDate(await reader.settle())
        assertUpToDate(await author.settle())
        XCTAssertEqual(try author.database.fetchSmartPlaylist(id: try XCTUnwrap(made.id))?.name, "Loved songs")

        try author.database.deleteSmartPlaylist(id: try XCTUnwrap(made.id))
        assertUpToDate(await author.settle())
        assertUpToDate(await reader.settle())
        XCTAssertEqual(try reader.database.fetchSmartPlaylists().map(\.name), ["Before linking"])
    }

    func testASongsStartAndStopFollowItAcrossDevicesAndThroughARename() async throws {
        let server = FakeFlaccyServer()
        let author = try makeDevice(server)
        let reader = try makeDevice(server)
        server.newCode("SECOND")
        let mine = try author.addTrack("Song")
        try reader.addTrack("Song", path: "elsewhere/song.flac")
        let early = SongTimes(startMs: 5_000)
        try author.database.setSongTimes(title: "Before", artist: "Linking", times: early)
        _ = try await author.connect()
        _ = try await reader.connect(code: "SECOND")
        let times = SongTimes(startMs: 12_000, stopMs: 150_000)
        try author.database.setSongTimes(title: "Song", artist: "Artist", times: times)
        assertUpToDate(await author.settle())
        assertUpToDate(await reader.settle())
        let key = try ServerSongIdentity.songKey(title: "Song", artist: "Artist")
        let earlyKey = try ServerSongIdentity.songKey(title: "Before", artist: "Linking")
        XCTAssertEqual(try reader.database.songTimes(), [key: times, earlyKey: early])

        try author.database.editTrackInfo(trackIDs: [try id(mine)], edit: TrackInfoEdit(fields: [.title], values: values("Renamed")))
        assertUpToDate(await author.settle())
        assertUpToDate(await reader.settle())
        let renamed = try ServerSongIdentity.songKey(title: "Renamed", artist: "Artist")
        XCTAssertEqual(try author.database.songTimes()[renamed], times)
        XCTAssertEqual(try reader.database.songTimes()[renamed], times)

        try reader.database.setSongTimes(title: "Renamed", artist: "Artist", times: SongTimes())
        assertUpToDate(await reader.settle())
        assertUpToDate(await author.settle())
        XCTAssertNil(try author.database.songTimes()[renamed])
    }

    func testADeviceLinkedBeforeEditsSyncedSendsItsEditsOnce() async throws {
        let server = FakeFlaccyServer()
        let author = try makeDevice(server)
        let reader = try makeDevice(server)
        server.newCode("SECOND")
        let mine = try author.addTrack("Song")
        _ = try await author.connect()
        assertUpToDate(await author.settle())
        try author.write { db in
            _ = try DatabaseManager.applyEdit(
                TrackInfoEdit(fields: [.title], values: self.values("Old edit")), trackIDs: [try self.id(mine)], at: Date(), recorder: nil, in: db
            )
            try db.execute(sql: "DELETE FROM sync_meta WHERE key = ?", arguments: [SyncImport.libraryEditsDone])
        }
        assertUpToDate(await author.settle())
        assertUpToDate(await author.settle())
        XCTAssertEqual(try author.pendingNames().count, 0)

        try reader.addTrack("Song", path: "elsewhere/song.flac")
        _ = try await reader.connect(code: "SECOND")
        assertUpToDate(await reader.settle())
        XCTAssertEqual(try title(reader, path: "elsewhere/song.flac"), "Old edit")
    }
}
