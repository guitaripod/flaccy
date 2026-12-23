import FlaccyCore
import GRDB
import XCTest
@testable import FlaccyEngine

/// An artist page's history read from the plays table: the artist's plays under any spelling of their name, the
/// spellings of a song folded, and the rank among every artist played.
final class ArtistListeningDatabaseTests: XCTestCase {

    private var directory: URL!
    private var db: DatabaseManager!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-artist-listening-\(UUID().uuidString)", isDirectory: true)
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

    func testAnArtistsPlaysFoldTheirNameAndSongSpellingsAndRankAmongArtists() throws {
        try db.insertScrobbles([
            play(daysAgo: 1, "Hoppípolla", "Sigur Rós"),
            play(daysAgo: 2, "Hoppipolla (Remastered)", "SIGUR ROS", duration: 0),
            play(daysAgo: 400, "Glósóli", "Sigur Rós"),
            play(daysAgo: 3, "Teardrop", "Massive Attack"),
            play(daysAgo: 4, "Teardrop", "Massive Attack"),
            play(daysAgo: 5, "Teardrop", "Massive Attack"),
            play(daysAgo: 6, "Teardrop", "Massive Attack"),
            play(daysAgo: 7, "Angel", "Portishead"),
        ])
        let sigur = try db.artistListening(artist: "Sigur Rós", now: now)
        XCTAssertEqual(sigur.plays, 3)
        XCTAssertEqual(sigur.rank, 2)
        XCTAssertEqual(sigur.songs.count, 2)
        XCTAssertEqual(sigur.songs.first?.plays, 2)
        XCTAssertEqual(sigur.songs.first?.unmeasuredPlays, 1)
        XCTAssertEqual(sigur.first?.title, "Glósóli")
        let year = Calendar.current.component(.year, from: now)
        XCTAssertEqual(sigur.years.last?.year, year)
        XCTAssertEqual(sigur.years.map(\.plays).reduce(0, +), 3)
        XCTAssertEqual(try db.artistListening(artist: "Massive Attack", now: now).rank, 1)
        XCTAssertEqual(try db.artistListening(artist: "Portishead", now: now).rank, 3)
        XCTAssertEqual(try db.artistListening(artist: "Nobody", now: now), ArtistListening())
        XCTAssertEqual(try db.artistListening(artist: "  ", now: now), ArtistListening())
    }

    func testPlaysAreCountedByCreditInAllAndOfLate() throws {
        try db.insertScrobbles([
            play(daysAgo: 1, "Teardrop", "Massive Attack"),
            play(daysAgo: 89, "Angel", "Massive Attack"),
            play(daysAgo: 91, "Safe from Harm", "Massive Attack"),
            play(daysAgo: 400, "Glory Box", "Portishead"),
        ])
        let plays = try db.playsByCredit(since: now.addingTimeInterval(-90 * 86_400))
        XCTAssertEqual(
            plays.sorted { $0.credit < $1.credit },
            [DiscoverLibrary.Plays(credit: "Massive Attack", all: 3, recent: 2), DiscoverLibrary.Plays(credit: "Portishead", all: 1, recent: 0)]
        )
    }
}
