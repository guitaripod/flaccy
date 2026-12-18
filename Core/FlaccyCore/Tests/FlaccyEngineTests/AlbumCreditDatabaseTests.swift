import FlaccyCore
import GRDB
import XCTest
@testable import FlaccyEngine

/// The credit pass over a real database: compilations adopt the covers their
/// tracks hoisted, and a settled library is resolved without a write. Mirrors
/// the adoption tests in `linux/library/src/db.rs`; the app target's
/// `DatabaseManagerCreditTests` covers how credits resolve.
final class AlbumCreditDatabaseTests: XCTestCase {

    private var directory: URL!
    private var db: DatabaseManager!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-credits-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func insert(_ path: String, artist: String, album: String) throws {
        try db.insertTrack(TrackRecord(
            fileURL: path, title: path, artist: artist, albumTitle: album, trackNumber: 1,
            duration: 200, dateAdded: Date(), playCount: 0, aiAnalyzed: false, codec: "FLAC"
        ))
    }

    private func totalChanges() throws -> Int {
        try db.dbQueue.read { $0.totalChangesCount }
    }

    func testACreditedReleaseAdoptsTheCoverItsTracksHoisted() throws {
        for (index, artist) in ["Composer A", "Composer B", "Composer C", "Composer D"].enumerated() {
            try insert("Score/\(index).flac", artist: artist, album: "Score")
        }
        try db.saveAlbumCoverArtIfMissing(title: "Score", artist: "Composer B", data: Data([1, 2, 3]))
        XCTAssertNil(try db.fetchAlbumArtwork(title: "Score", artist: AlbumCredit.variousArtists))

        XCTAssertEqual(try db.resolveAlbumCredits(), 4)

        XCTAssertEqual(try db.fetchAlbumArtwork(title: "Score", artist: AlbumCredit.variousArtists), Data([1, 2, 3]))
    }

    func testASettledLibraryIsResolvedWithoutWriting() throws {
        for (index, artist) in ["Composer A", "Composer B"].enumerated() {
            try insert("Score/\(index).flac", artist: artist, album: "Score")
        }
        try insert("Solo/0.flac", artist: "Solo Artist", album: "Solo")
        try db.saveAlbumCoverArtIfMissing(title: "Score", artist: "Composer A", data: Data([1]))
        try db.saveAlbumCoverArtIfMissing(title: "Solo", artist: "Solo Artist", data: Data([7]))
        try db.resolveAlbumCredits()

        let before = try totalChanges()
        XCTAssertEqual(try db.resolveAlbumCredits(), 0)
        XCTAssertEqual(try totalChanges(), before)
        XCTAssertEqual(try db.fetchAlbumArtwork(title: "Score", artist: AlbumCredit.variousArtists), Data([1]))
    }

    func testAdoptionNeverOverwritesACoverTheCreditAlreadyHas() throws {
        for (index, artist) in ["Composer A", "Composer B"].enumerated() {
            try insert("Score/\(index).flac", artist: artist, album: "Score")
        }
        try db.saveAlbumCoverArtIfMissing(title: "Score", artist: AlbumCredit.variousArtists, data: Data([5]))
        try db.saveAlbumCoverArtIfMissing(title: "Score", artist: "Composer A", data: Data([1]))

        XCTAssertEqual(try db.resolveAlbumCredits(), 2)
        XCTAssertEqual(try db.resolveAlbumCredits(), 0)

        XCTAssertEqual(try db.fetchAlbumArtwork(title: "Score", artist: AlbumCredit.variousArtists), Data([5]))
    }

    /// Five artists' "Greatest Hits" on one server, as the server sends them: each release with its own
    /// album id and album artist.
    private let greatestHits = [
        ("al-chains", "Alice In Chains", 10), ("al-avril", "Avril Lavigne", 20), ("al-foo", "Foo Fighters", 16),
        ("al-gnr", "Guns N Roses", 14), ("al-pitbull", "Pitbull", 13),
    ]

    private func greatestHitsSongs() -> [(songID: String, facts: RemoteSongFacts)] {
        greatestHits.flatMap { album, artist, count in
            (1...count).map { track in
                (songID: "\(album)-\(track)", facts: RemoteSongFacts(
                    title: "Song \(track)", artist: artist, albumTitle: "Greatest Hits", albumArtist: artist,
                    trackNumber: track, duration: 200, suffix: "flac", size: 30_000_000, coverArt: album, albumId: album,
                    codec: "FLAC", bitDepth: 16, sampleRate: 44_100, channels: 2, fingerprint: nil
                ))
            }
        }
    }

    private func storedCredits() throws -> [String: Set<String>] {
        try db.dbQueue.read { db in
            var credits: [String: Set<String>] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT artist, albumArtist FROM tracks") {
                credits[row["artist"], default: []].insert(row["albumArtist"])
            }
            return credits
        }
    }

    /// The library the old pass left on the iPhone: it read the server's five "Greatest Hits" as one
    /// release and wrote the majority credit, Avril Lavigne, over all 73 rows. Scoping clusters by server
    /// album cannot undo that alone, since every cluster now agrees on the wrong tag; the one full
    /// metadata refresh `RemoteCatalogSync` makes per server puts each song's own album artist back.
    func testAFullServerRefreshUndoesTheMajorityCreditTheOldPassWroteOverEveryRelease() throws {
        let server = "srv"
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try db.saveRemoteServer(RemoteServerRecord(
            id: server, name: "arch", baseURL: "http://arch:4545", username: "", authKind: .apiKey, addedAt: now
        ))
        let songs = greatestHitsSongs()
        try db.applyRemoteCatalog(RemoteCatalogChange(
            serverID: server, inserts: songs, updates: [], newVersions: [], removedSongIDs: [], now: now
        ))
        try db.dbQueue.write { try $0.execute(sql: "UPDATE tracks SET albumArtist = 'Avril Lavigne'") }

        XCTAssertEqual(try db.resolveAlbumCredits(), 0)
        XCTAssertEqual(try storedCredits()["Foo Fighters"], ["Avril Lavigne"])

        try db.applyRemoteCatalog(RemoteCatalogChange(
            serverID: server, inserts: [], updates: songs, newVersions: [], removedSongIDs: [], now: now
        ))
        XCTAssertEqual(try db.resolveAlbumCredits(), 0)

        let credits = try storedCredits()
        for (_, artist, _) in greatestHits {
            XCTAssertEqual(credits[artist], [artist])
        }
    }
}
