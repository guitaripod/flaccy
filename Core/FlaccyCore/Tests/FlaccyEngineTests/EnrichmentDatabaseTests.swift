import FlaccyCore
import GRDB
import XCTest
@testable import FlaccyEngine

/// What the job writes about an artist's photo, and what waits for another try. Mirrors the tests of
/// `linux/library/src/db.rs`.
final class EnrichmentDatabaseTests: XCTestCase {

    private var directory: URL!
    private var db: DatabaseManager!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-enrichment-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func insert(_ album: String, by artist: String) throws {
        try db.insertTrack(TrackRecord(
            fileURL: "\(artist)/\(album)/01.flac", title: "Song", artist: artist, albumTitle: album, trackNumber: 1,
            duration: 100, dateAdded: Date(), playCount: 0, aiAnalyzed: true, codec: "FLAC"
        ))
    }

    func testAPhotoThatMayBeSomebodyElsesIsLookedUpOnceMoreAndStaysUntilTheAnswer() throws {
        let deezer = "https://cdn-images.dzcdn.net/images/artist/abc/1000x1000-000000-80-0-0.jpg"
        for (name, photo) in [("Alpha", deezer), ("Beta", "https://example.org/beta.jpg"), ("Gamma", deezer), ("Delta", nil)] {
            try insert("Album", by: name)
            try db.applyArtistEnrichment(
                name: name, bio: nil, imageURL: photo, hasNoImage: false, musicBrainzID: nil,
                record: EnrichmentRecord(
                    scope: .artist, key: EnrichmentKey.artist(name), version: 1,
                    status: photo == nil ? .exhausted : .satisfied, fields: photo == nil ? [] : .artistImage
                )
            )
        }
        func due() throws -> [String] {
            try db.dueArtistNames(version: EnrichmentScope.artist.currentVersion, now: Date(), limit: 10)
        }
        XCTAssertEqual(try due(), ["Delta"])
        try db.dbQueue.write { try $0.execute(sql: EnrichmentPolicy.doubtPortraitsSQL) }
        XCTAssertEqual(try due(), ["Alpha", "Delta", "Gamma"])
        XCTAssertEqual(try db.fetchArtist(name: "Alpha")?.imageURL, deezer)

        func settle(_ name: String, _ photo: String?, _ failure: EnrichmentFailure?) throws -> Bool {
            var record = try XCTUnwrap(db.fetchEnrichmentRecord(scope: .artist, key: EnrichmentKey.artist(name)))
            EnrichmentPolicy.apply(
                to: &record, scope: .artist, resolved: photo == nil ? [] : .artistImage, failure: failure, now: Date()
            )
            return try db.applyArtistEnrichment(
                name: name, bio: nil, imageURL: photo, hasNoImage: failure == .notFound, musicBrainzID: nil, record: record
            )
        }
        XCTAssertFalse(try settle("Alpha", nil, .rateLimited))
        XCTAssertEqual(try db.fetchArtist(name: "Alpha")?.imageURL, deezer)
        XCTAssertTrue(try settle("Alpha", nil, .notFound))
        XCTAssertNil(try db.fetchArtist(name: "Alpha")?.imageURL)
        XCTAssertFalse(try settle("Beta", "https://example.org/beta.jpg", nil))
        XCTAssertTrue(try settle("Gamma", "https://example.org/gamma.jpg", nil))
        XCTAssertEqual(try db.fetchArtist(name: "Gamma")?.imageURL, "https://example.org/gamma.jpg")
        XCTAssertEqual(try due(), ["Delta"])
    }

    func testWhatABusySourcePutOffIsUnfinishedAndSaysWhenToLookAgain() throws {
        for album in ["First", "Second", "Third"] { try insert(album, by: "Alpha") }
        let began = Date(timeIntervalSince1970: 1_787_313_600)
        XCTAssertNil(try db.nextDeferredEnrichment(since: began))
        func attempt(_ album: String, _ failure: EnrichmentFailure, minutes: TimeInterval) throws {
            var record = EnrichmentRecord(scope: .album, key: EnrichmentKey.album(title: album, artist: "Alpha"))
            EnrichmentPolicy.apply(
                to: &record, scope: .album, resolved: .cover, failure: failure, now: began.addingTimeInterval(minutes * 60)
            )
            try db.upsertEnrichmentRecord(record)
        }
        try attempt("First", .rateLimited, minutes: 2)
        try attempt("Second", .rateLimited, minutes: 1)
        try attempt("Third", .notFound, minutes: 0)
        try attempt("No longer here", .rateLimited, minutes: -60)

        XCTAssertEqual(try db.nextDeferredEnrichment(since: began), began.addingTimeInterval(16 * 60))
        XCTAssertEqual(try db.countDue(scope: .album, version: EnrichmentScope.album.currentVersion, now: began), 0)
        XCTAssertEqual(try db.countUnfinished(scope: .album), 3)
        try db.upsertEnrichmentRecord(EnrichmentRecord(
            scope: .album, key: EnrichmentKey.album(title: "Third", artist: "Alpha"),
            version: EnrichmentScope.album.currentVersion, status: .exhausted, fields: .cover, attempts: 4
        ))
        XCTAssertEqual(try db.countUnfinished(scope: .album), 2)
        XCTAssertNil(try db.nextDeferredEnrichment(since: began.addingTimeInterval(30 * 60)))
    }
}
