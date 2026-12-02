import FlaccyCore
import GRDB
import XCTest
@testable import FlaccyEngine

/// A multi-disc release is one album. The disc marker on the album title and
/// the spellings of the compilation credit must not split it into one card per
/// disc, which is how a four-disc soundtrack read as four albums.
final class AlbumGroupingDatabaseTests: XCTestCase {

    private var directory: URL!
    private var db: DatabaseManager!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-grouping-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func insertDiscs(_ discs: Int, tag: (Int) -> String) throws {
        for disc in 1...discs {
            for number in 1...3 {
                try db.insertTrack(TrackRecord(
                    fileURL: "Score/Disc \(disc)/\(number).flac",
                    title: "Track \(disc)-\(number)",
                    artist: "Composer \(number)",
                    albumTitle: "Score (Disc \(disc))",
                    albumArtist: tag(disc),
                    trackNumber: number,
                    duration: 100,
                    dateAdded: Date(),
                    playCount: 0,
                    aiAnalyzed: false,
                    codec: "FLAC"
                ))
            }
        }
    }

    func testTheDiscsOfOneReleaseGroupAsOneAlbum() throws {
        try insertDiscs(4) { $0 == 1 ? "Various" : "Various Artists" }
        try db.resolveAlbumCredits()

        let albums = try db.fetchAlbumsWithTracksLightweight()
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums.first?.tracks.count, 12)
    }

    func testDiscTitlesAloneGroupWithoutADiscTag() throws {
        try insertDiscs(4) { _ in "Various Artists" }

        let albums = try db.fetchAlbumsWithTracksLightweight()
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums.first?.tracks.count, 12)
    }

    func testTheGroupingKeyFoldsDiscMarkersAndCase() {
        XCTAssertEqual(
            DatabaseManager.albumGroupingKey(albumTitle: "Score (Disc 1)", credit: "Various Artists"),
            DatabaseManager.albumGroupingKey(albumTitle: "score - CD 4", credit: "Various Artists")
        )
        XCTAssertNotEqual(
            DatabaseManager.albumGroupingKey(albumTitle: "Greatest Hits Vol. 1", credit: "Band"),
            DatabaseManager.albumGroupingKey(albumTitle: "Greatest Hits Vol. 2", credit: "Band")
        )
    }

    func testAFoldedReleaseFindsTheCoverStoredUnderADiscTitle() throws {
        try db.saveAlbumCoverArtIfMissing(
            title: "Score (Disc 2)", artist: AlbumCredit.variousArtists, data: Data([5, 5])
        )

        XCTAssertEqual(
            try db.fetchAlbumArtwork(title: "Score", artist: AlbumCredit.variousArtists),
            Data([5, 5])
        )
        XCTAssertNil(try db.fetchAlbumArtwork(title: "Other", artist: AlbumCredit.variousArtists))
    }
}
