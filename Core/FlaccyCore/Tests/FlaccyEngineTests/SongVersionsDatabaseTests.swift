import FlaccyCore
import GRDB
import XCTest
@testable import FlaccyEngine

/// The database half of Song Versions: the one-time title cleanup of v28 and the person's own pick of a copy. The
/// fixtures mirror `linux/library/src/scanner.rs` and `linux/library/src/db.rs`.
final class SongVersionsDatabaseTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-versions-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var databasePath: String {
        directory.appendingPathComponent("library.sqlite").path
    }

    func testALibraryIndexedWithNumberedTitlesIsCleanedOnceInPlace() throws {
        var configuration = Configuration()
        configuration.prepareDatabase { db in db.add(function: DatabaseManager.enrichmentKeyNormalizer) }
        let queue = try DatabaseQueue(path: databasePath, configuration: configuration)
        try DatabaseManager.migrator().migrate(queue, upTo: "v27")
        try queue.write { db in
            try db.execute(sql: """
                INSERT INTO tracks (fileURL, title, artist, albumTitle, trackNumber, duration, dateAdded, remoteServer)
                VALUES ('Kanye/Dropout/04 - Jesus Walks.flac', '04 - Jesus Walks', 'Kanye West', 'The College Dropout', 4, 193.7, '2024-01-01 00:00:00.000', NULL),
                       ('Kanye/Hits/99 Problems.flac', '99 Problems', 'Jay-Z', 'The Black Album', 1, 234, '2024-01-01 00:00:00.000', NULL),
                       ('remote://home/7', '07 - Jesus Walks', 'Kanye West', 'Late Orchestration', 7, 193.6, '2024-01-01 00:00:00.000', 'home')
                """)
            try db.execute(sql: """
                INSERT INTO scrobbles (trackTitle, artist, albumTitle, timestamp, duration, submitted, titleKey, artistKey, albumKey)
                VALUES ('04 - Jesus Walks', 'Kanye West', 'I''m Good', '2024-01-01 00:00:00.000', 0, 1, '04jesuswalks', 'kanyewest', 'imgood'),
                       ('Jesus Walks', 'Kanye West', 'The College Dropout', '2024-01-02 00:00:00.000', 0, 1, 'jesuswalks', 'kanyewest', 'thecollegedropout')
                """)
        }
        let idBefore = try queue.read { try Int64.fetchOne($0, sql: "SELECT id FROM tracks WHERE trackNumber = 4") }
        try queue.close()

        let manager = try DatabaseManager(path: databasePath)
        let titles = try manager.dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT id, title FROM tracks ORDER BY id").map { [$0["title"] as String] }
        }
        XCTAssertEqual(titles, [["Jesus Walks"], ["99 Problems"], ["07 - Jesus Walks"]])
        let idAfter = try manager.dbQueue.read { try Int64.fetchOne($0, sql: "SELECT id FROM tracks WHERE trackNumber = 4") }
        XCTAssertEqual(idAfter, idBefore)
        let keys = try manager.dbQueue.read { try String.fetchAll($0, sql: "SELECT titleKey FROM scrobbles ORDER BY timestamp") }
        XCTAssertEqual(keys, ["jesuswalks", "jesuswalks"])
    }

    func testAPickIsStoredReplacedAndForgotten() throws {
        let manager = try DatabaseManager(path: databasePath)
        XCTAssertEqual(try manager.preferredSongVersions(), [:])
        try manager.setPreferredSongVersion(workKey: "kanyewest\u{0}jesuswalks", fileURL: "Kanye/I'm Good/04 - Jesus Walks.flac")
        try manager.setPreferredSongVersion(workKey: "kanyewest\u{0}jesuswalks", fileURL: "Kanye/Dropout/07 - Jesus Walks.flac")
        XCTAssertEqual(try manager.preferredSongVersions(), ["kanyewest\u{0}jesuswalks": "Kanye/Dropout/07 - Jesus Walks.flac"])
        try manager.setPreferredSongVersion(workKey: "kanyewest\u{0}jesuswalks", fileURL: nil)
        XCTAssertEqual(try manager.preferredSongVersions(), [:])
    }
}
