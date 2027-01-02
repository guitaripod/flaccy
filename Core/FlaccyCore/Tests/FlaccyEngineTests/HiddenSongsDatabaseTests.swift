import FlaccyCore
import GRDB
import XCTest
@testable import FlaccyEngine

/// A hidden song leaves everything that shows or plays the library, and nothing else about it changes.
final class HiddenSongsDatabaseTests: XCTestCase {

    private var directory: URL!
    private var db: DatabaseManager!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-hidden-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: directory)
    }

    @discardableResult
    private func add(_ title: String, album: String) throws -> TrackRecord {
        try db.insertTrack(TrackRecord(
            fileURL: "\(album)/\(title).flac", title: title, artist: "The Artist", albumTitle: album, albumArtist: nil,
            trackNumber: 1, duration: 200, dateAdded: Date(), playCount: 0, aiAnalyzed: false, codec: "FLAC"
        ))
    }

    private func shown() throws -> [String] {
        try db.fetchAlbumsWithTracksLightweight().flatMap { album in album.tracks.map { "\($0.albumTitle)/\($0.title)" } }.sorted()
    }

    func testAHiddenSongLeavesTheLibraryKeepsItsPlaylistPlaceAndComesBack() throws {
        let intro = try add("Intro", album: "One")
        try add("Song", album: "One")
        try add("Intro", album: "Two")
        let playlist = try XCTUnwrap(try db.createPlaylist(name: "Mix").id)
        try db.addTrackToPlaylist(playlistId: playlist, trackFileURL: intro.fileURL)

        let keys = try db.hideSongs(fileURLs: [intro.fileURL])
        XCTAssertEqual(keys.count, 1)
        XCTAssertEqual(try db.hideSongs(fileURLs: [intro.fileURL]), [], "hiding twice changes nothing")
        XCTAssertEqual(try shown(), ["One/Song", "Two/Intro"])
        XCTAssertEqual(try db.fetchShownTracks().count, 2)
        XCTAssertEqual(try db.hiddenTrackPaths(), [intro.fileURL])
        let entries = try db.fetchPlaylistEntries(playlistId: playlist)
        XCTAssertEqual(entries.map(\.isHidden), [true])
        XCTAssertEqual(entries.first?.track?.title, "Intro")

        XCTAssertEqual(try db.showHiddenSongs(keys: keys), 1)
        XCTAssertEqual(try shown(), ["One/Intro", "One/Song", "Two/Intro"])
        XCTAssertEqual(try db.fetchPlaylistEntries(playlistId: playlist).map(\.isHidden), [false])
    }

    func testAnOpenPlaylistHearsThatItsSongIsHiddenAndThatItIsBack() async throws {
        let intro = try add("Intro", album: "One")
        let playlist = try XCTUnwrap(try db.createPlaylist(name: "Mix").id)
        try db.addTrackToPlaylist(playlistId: playlist, trackFileURL: intro.fileURL)
        let (states, continuation) = AsyncStream.makeStream(of: [Bool].self)
        let token = db.observePlaylistEntries(playlistId: playlist) { entries in
            continuation.yield(entries.map(\.isHidden))
        }
        defer { token.cancel() }
        let timeout = Task {
            try await Task.sleep(for: .seconds(5))
            continuation.finish()
        }
        defer { timeout.cancel() }
        var heard = states.makeAsyncIterator()
        let first = await heard.next()
        XCTAssertEqual(first, [false])
        let keys = try db.hideSongs(fileURLs: [intro.fileURL])
        let second = await heard.next()
        XCTAssertEqual(second, [true])
        try db.showHiddenSongs(keys: keys)
        let third = await heard.next()
        XCTAssertEqual(third, [false])
    }

    func testAHiddenSongStaysHiddenWhenItsFileLeavesAndReturnsInAnotherEdition() throws {
        let intro = try add("Intro", album: "One")
        try add("Song", album: "One")
        try db.hideSongs(fileURLs: [intro.fileURL])
        try db.deleteTrack(id: try XCTUnwrap(intro.id))
        try add("Intro", album: "One (Deluxe Edition)")
        XCTAssertEqual(try shown(), ["One/Song"])
    }

    func testAHiddenSongStaysHiddenUnderTheNameGetInfoGivesItAndAfterARevert() throws {
        let intro = try add("Intro", album: "One")
        try add("Song", album: "One")
        try db.hideSongs(fileURLs: [intro.fileURL])
        let values = TrackInfoValues(
            title: "Opening", artist: "The Artist", albumTitle: "One", albumArtist: nil, trackNumber: 1, discNumber: nil
        )
        let id = try XCTUnwrap(intro.id)
        try db.editTrackInfo(trackIDs: [id], edit: TrackInfoEdit(fields: [.title], values: values))
        XCTAssertEqual(try shown(), ["One/Song"])
        XCTAssertEqual(try db.hiddenSongs().map(\.song.title), ["Opening"])
        try db.revertTrackInfo(trackIDs: [id])
        XCTAssertEqual(try shown(), ["One/Song"])
    }

    func testASmartPlaylistLeavesAHiddenSongOut() throws {
        let intro = try add("Intro", album: "One")
        try add("Song", album: "One")
        try db.hideSongs(fileURLs: [intro.fileURL])
        let rules = SmartPlaylistRules(conditions: [SmartCondition(field: .album, op: .is, text: "One")])
        let rows = try db.dbQueue.read { try DatabaseManager.lightweightAlbumRows($0) }
        let songs = DatabaseManager.smartSongs(rules: rules, tracks: rows.0, infos: rows.1, now: Date())
        XCTAssertEqual(songs.fileURLs, ["One/Song.flac"])
    }
}
