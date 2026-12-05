import FlaccyCore
import GRDB
import XCTest
@testable import FlaccyEngine

/// Smart playlists over a real database: stored rules, songs worked out from the library with the album's year and
/// genre, and an open playlist that follows a love. Mirrors the tests in `linux/library/src/db/smart_playlists.rs`.
final class SmartPlaylistDatabaseTests: XCTestCase {

    private var directory: URL!
    private var db: DatabaseManager!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-smart-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: directory)
    }

    @discardableResult
    private func insert(
        _ path: String, title: String, artist: String, album: String, number: Int, plays: Int = 0, codec: String = "FLAC"
    ) throws -> Int64 {
        try XCTUnwrap(db.insertTrack(TrackRecord(
            fileURL: path, title: title, artist: artist, albumTitle: album, trackNumber: number,
            duration: 240, dateAdded: Date(), playCount: plays, aiAnalyzed: false, codec: codec
        )).id)
    }

    private func seed() throws {
        let one = try insert("takk/1.flac", title: "Glósóli", artist: "Sigur Rós", album: "Takk", number: 3, plays: 4)
        try insert("takk/2.flac", title: "Hoppípolla", artist: "Sigur Rós", album: "Takk", number: 4, plays: 9)
        let mezzanine = try insert("mezz/1.mp3", title: "Teardrop", artist: "Massive Attack", album: "Mezzanine", number: 3, codec: "MP3")
        try db.setAlbumDetails(trackIDs: [one], displayTitle: "Takk", displayArtist: "Sigur Rós", year: .some("2005"), genre: .some("Post-Rock"))
        try db.setAlbumDetails(trackIDs: [mezzanine], displayTitle: "Mezzanine", displayArtist: "Massive Attack", year: .some("1998-04-20"), genre: .some("Trip Hop"))
    }

    func testRulesAreStoredAndTheirSongsComeFromTheLibrary() throws {
        try seed()
        let rules = SmartPlaylistRules(match: .all, conditions: [
            SmartCondition(field: .genre, op: .contains, text: "rock"),
            SmartCondition(field: .year, op: .lessThan, number: 2010),
        ])
        let record = try db.createSmartPlaylist(name: "Post-rock", rules: rules)
        let id = try XCTUnwrap(record.id)
        XCTAssertEqual(try db.fetchSmartPlaylists().map(\.name), ["Post-rock"])
        XCTAssertEqual(try db.fetchSmartPlaylist(id: id)?.decodedRules, rules)

        let songs = try db.smartPlaylistSongs(rules: rules)
        XCTAssertEqual(songs.fileURLs, ["takk/1.flac", "takk/2.flac"])
        XCTAssertEqual(songs.seconds, 480)

        let year = SmartPlaylistRules(conditions: [SmartCondition(field: .year, op: .is, number: 1998)])
        XCTAssertEqual(try db.smartPlaylistSongs(rules: year).fileURLs, ["mezz/1.mp3"])
        let lossy = SmartPlaylistRules(conditions: [SmartCondition(field: .lossless, op: .isFalse)])
        XCTAssertEqual(try db.smartPlaylistSongs(rules: lossy).fileURLs, ["mezz/1.mp3"])

        let top = SmartPlaylistRules(limit: SmartLimit(count: 1, unit: .songs, by: .mostPlayed))
        try db.updateSmartPlaylist(id: id, name: "Top", rules: top)
        XCTAssertEqual(try db.fetchSmartPlaylist(id: id)?.name, "Top")
        XCTAssertEqual(try db.smartPlaylistSummaries()[id]?.fileURLs, ["takk/2.flac"])

        try db.deleteSmartPlaylist(id: id)
        XCTAssertTrue(try db.fetchSmartPlaylists().isEmpty)
    }

    func testRulesThatCannotBeReadMatchNothing() throws {
        try seed()
        try db.dbQueue.write { db in
            try db.execute(sql: "INSERT INTO smartPlaylists (name, rules, createdAt) VALUES ('Broken', '{', ?)", arguments: [Date()])
        }
        let record = try XCTUnwrap(db.fetchSmartPlaylists().first)
        XCTAssertEqual(try db.smartPlaylistSummaries()[XCTUnwrap(record.id)]?.fileURLs, [])
    }

    @MainActor
    func testAnOpenSmartPlaylistFollowsALoveAndGoesWhenDeleted() throws {
        try seed()
        let record = try db.createSmartPlaylist(name: "Loved", rules: SmartPlaylistRules(conditions: [SmartCondition(field: .loved, op: .isTrue)]))
        let id = try XCTUnwrap(record.id)
        var seen: [SmartPlaylistSongs?] = []
        let first = expectation(description: "first")
        let loved = expectation(description: "loved")
        let gone = expectation(description: "gone")
        let token = db.observeSmartPlaylistSongs(id: id) { songs in
            seen.append(songs)
            switch seen.count {
            case 1: first.fulfill()
            case 2: loved.fulfill()
            case 3: gone.fulfill()
            default: break
            }
        }
        wait(for: [first], timeout: 5)
        try db.markLoved(paths: ["mezz/1.mp3"], loved: true)
        wait(for: [loved], timeout: 5)
        try db.deleteSmartPlaylist(id: id)
        wait(for: [gone], timeout: 5)
        token.cancel()
        XCTAssertEqual(seen.map { $0?.fileURLs }, [[], ["mezz/1.mp3"], nil])
    }
}
