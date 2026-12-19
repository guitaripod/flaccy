import FlaccyCore
import GRDB
import XCTest
@testable import FlaccyEngine

/// Behind the Song's history of one song read from the plays table: its plays under any spelling of the title and the
/// artist, its place among the artist's songs and among every song played.
final class SongListeningDatabaseTests: XCTestCase {

    private var directory: URL!
    private var db: DatabaseManager!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-song-listening-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func play(daysAgo: Double, _ title: String, _ artist: String, duration: Int = 200) -> ScrobbleRecord {
        ScrobbleRecord(
            trackTitle: title, artist: artist, albumTitle: "Album",
            timestamp: now.addingTimeInterval(-daysAgo * 86_400), duration: duration, submitted: true
        )
    }

    func testASongsPlaysFoldSpellingsAndRankAmongTheArtistAndEverySong() throws {
        try db.insertScrobbles([
            play(daysAgo: 1, "Hoppípolla", "Sigur Rós"),
            play(daysAgo: 2, "Hoppipolla (Remastered)", "SIGUR ROS", duration: 0),
            play(daysAgo: 800, "Hoppípolla", "Sigur Rós"),
            play(daysAgo: 400, "Glósóli", "Sigur Rós"),
            play(daysAgo: 3, "Teardrop", "Massive Attack"),
            play(daysAgo: 4, "Teardrop", "Massive Attack"),
            play(daysAgo: 5, "Teardrop", "Massive Attack"),
            play(daysAgo: 6, "Teardrop", "Massive Attack"),
            play(daysAgo: 7, "Angel", "Massive Attack"),
        ])
        let hoppipolla = try db.songListening(title: "Hoppípolla", artist: "Sigur Rós", now: now)
        XCTAssertEqual(hoppipolla.plays, 3)
        XCTAssertEqual(hoppipolla.unmeasuredPlays, 1)
        XCTAssertEqual(hoppipolla.measuredSeconds, 400)
        XCTAssertEqual(hoppipolla.firstTimestamp, Int64(now.timeIntervalSince1970) - 800 * 86_400)
        XCTAssertEqual(hoppipolla.lastTimestamp, Int64(now.timeIntervalSince1970) - 86_400)
        XCTAssertEqual(hoppipolla.rankInArtist, 1)
        XCTAssertEqual(hoppipolla.artistSongsPlayed, 2)
        XCTAssertEqual(hoppipolla.rank, 2)
        XCTAssertEqual(hoppipolla.years.map(\.plays).reduce(0, +), 3)
        XCTAssertEqual(hoppipolla.years.last?.year, Calendar.current.component(.year, from: now))
        XCTAssertEqual(hoppipolla.standing, .ranked(rank: 2, plays: 3))

        let teardrop = try db.songListening(title: "Teardrop", artist: "Massive Attack", now: now)
        XCTAssertEqual(teardrop.standing, .mostPlayed(plays: 4))

        let angel = try db.songListening(title: "Angel", artist: "Massive Attack", now: now)
        XCTAssertEqual(angel.rankInArtist, 2)
        XCTAssertEqual(angel.rank, 3)

        XCTAssertEqual(try db.songListening(title: "Unheard", artist: "Sigur Rós", now: now).standing, .firstListen)
        XCTAssertEqual(try db.songListening(title: "  ", artist: "Sigur Rós", now: now), SongListening())
        XCTAssertEqual(try db.songListening(title: "Song", artist: "", now: now), SongListening())
    }
}
