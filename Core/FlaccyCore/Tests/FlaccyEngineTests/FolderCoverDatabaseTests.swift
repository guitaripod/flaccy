import FlaccyCore
import GRDB
import XCTest
@testable import FlaccyEngine

/// What the database says of the library folder's songs when pictures beside them are looked through.
final class FolderCoverDatabaseTests: XCTestCase {

    private var directory: URL!
    private var db: DatabaseManager!
    private let picture = Data(repeating: 0xC1, count: 64)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-folder-covers-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func insert(
        _ path: String, artist: String = "North Window", album: String, albumArtist: String? = nil,
        picture: Data? = nil, remoteServer: String? = nil
    ) throws {
        var record = TrackRecord(
            fileURL: path, title: path, artist: artist, albumTitle: album, albumArtist: albumArtist, trackNumber: 1,
            duration: 200, artworkData: picture, dateAdded: Date(), playCount: 0, aiAnalyzed: false, codec: "FLAC"
        )
        record.remoteServer = remoteServer
        try db.insertTracks([record])
    }

    func testOnlySongsOfTheFolderWithoutAnyCoverAreAskedFor() throws {
        try insert("B/1.flac", artist: "North Window feat. Bo", album: "Bare", albumArtist: "North Window")
        try insert("A/1.flac", album: "Bare")
        try insert("C/1.flac", album: "Found", picture: picture)
        try insert("D/1.flac", album: "Chosen")
        try insert("E/1.flac", album: "")
        try insert("remote://server/song", album: "Streamed", remoteServer: "server")
        try db.saveCustomCover(picture, forKeys: [("Chosen", "North Window")])

        XCTAssertEqual(try db.fetchFolderSongsWithoutCover(), [
            FolderSong(path: "A/1.flac", albumTitle: "Bare", artist: "North Window", credit: "North Window"),
            FolderSong(path: "B/1.flac", albumTitle: "Bare", artist: "North Window feat. Bo", credit: "North Window"),
        ])
    }

    func testEverySongOfTheFolderIsCountedForItsAlbum() throws {
        try insert("A/1.flac", album: "One", picture: picture)
        try insert("A/2.flac", album: "Two")
        try insert("remote://server/song", album: "Streamed", remoteServer: "server")

        let songs = try db.fetchFolderAlbumTitles().sorted { $0.path < $1.path }
        XCTAssertEqual(songs.map(\.path), ["A/1.flac", "A/2.flac"])
        XCTAssertEqual(songs.map(\.albumTitle), ["One", "Two"])
    }
}
