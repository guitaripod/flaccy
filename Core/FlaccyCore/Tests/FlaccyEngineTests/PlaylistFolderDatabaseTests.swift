import FlaccyCore
import GRDB
import XCTest
@testable import FlaccyEngine

final class PlaylistFolderDatabaseTests: XCTestCase {

    private var directory: URL!
    private var db: DatabaseManager!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-folders-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try DatabaseManager(path: databasePath)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private var databasePath: String {
        directory.appendingPathComponent("library.sqlite").path
    }

    func testMigrationFromV36KeepsPlaylistsAndAddsFolders() throws {
        db = nil
        try FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var configuration = Configuration()
        configuration.prepareDatabase { db in db.add(function: DatabaseManager.enrichmentKeyNormalizer) }
        let queue = try DatabaseQueue(path: databasePath, configuration: configuration)
        try DatabaseManager.migrator().migrate(queue, upTo: "v36")
        try queue.write { db in
            try db.execute(
                sql: "INSERT INTO playlists (name, createdAt) VALUES ('Old Mix', '2024-01-01 00:00:00.000')"
            )
        }
        try queue.close()

        db = try DatabaseManager(path: databasePath)
        let old = try XCTUnwrap(try db.fetchAllPlaylists().first)
        XCTAssertEqual(old.name, "Old Mix")
        XCTAssertNil(old.folderId)
        XCTAssertEqual(try db.fetchAllFolders(), [])

        let folder = try db.createFolder(name: "Road")
        let moved = try XCTUnwrap(old.id)
        try db.movePlaylist(id: moved, toFolder: folder.id)
        XCTAssertEqual(try db.fetchAllPlaylists().first?.folderId, folder.id)
    }

    func testFoldersAreCreatedInOrderRenamedAndValidated() throws {
        let late = try db.createFolder(name: "  Late  ")
        XCTAssertEqual(late.name, "Late")
        XCTAssertEqual(late.position, 0)
        let gym = try db.createFolder(name: "Gym")
        XCTAssertEqual(gym.position, 1)
        let early = try db.createFolder(name: "Early")
        XCTAssertEqual(early.position, 2)
        XCTAssertEqual(try db.fetchAllFolders().map(\.name), ["Late", "Gym", "Early"])

        let earlyID = try XCTUnwrap(early.id)
        try db.renameFolder(id: earlyID, name: "  First  ")
        XCTAssertEqual(try db.fetchAllFolders().map(\.name), ["Late", "Gym", "First"])

        XCTAssertThrowsError(try db.createFolder(name: "   ")) { error in
            XCTAssertEqual(error as? PlaylistFolderError, .emptyName)
        }
        XCTAssertThrowsError(try db.renameFolder(id: earlyID, name: "\n")) { error in
            XCTAssertEqual(error as? PlaylistFolderError, .emptyName)
        }
        XCTAssertThrowsError(try db.renameFolder(id: 9_999, name: "Gone")) { error in
            XCTAssertEqual(error as? PlaylistFolderError, .folderNotFound)
        }
    }

    func testDeletingAFolderKeepsItsPlaylistsAliveAndUnfiled() throws {
        let folder = try db.createFolder(name: "Road")
        let folderID = try XCTUnwrap(folder.id)
        let inside = try db.createPlaylist(name: "Drive", folderId: folderID)
        let outside = try db.createPlaylist(name: "Home")
        XCTAssertEqual(try db.fetchAllPlaylists().first { $0.id == inside.id }?.folderId, folderID)

        try db.deleteFolder(id: folderID)
        XCTAssertEqual(try db.fetchAllFolders(), [])
        let remaining = try db.fetchAllPlaylists()
        XCTAssertEqual(Set(remaining.compactMap(\.name)), ["Drive", "Home"])
        XCTAssertEqual(try db.fetchAllPlaylists().first { $0.id == inside.id }?.folderId, nil)
        XCTAssertEqual(try db.fetchAllPlaylists().first { $0.id == outside.id }?.folderId, nil)
    }

    func testMovingAFilesAndReturnsAPlaylistAndValidatesTheFolder() throws {
        let folder = try XCTUnwrap(try db.createFolder(name: "Road").id)
        let playlist = try XCTUnwrap(try db.createPlaylist(name: "Mix").id)
        try db.movePlaylist(id: playlist, toFolder: folder)
        XCTAssertEqual(try db.fetchAllPlaylists().first?.folderId, folder)

        XCTAssertThrowsError(try db.movePlaylist(id: playlist, toFolder: 9_999)) { error in
            XCTAssertEqual(error as? PlaylistFolderError, .folderNotFound)
        }
        XCTAssertEqual(try db.fetchAllPlaylists().first?.folderId, folder)

        XCTAssertThrowsError(try db.movePlaylist(id: 9_999, toFolder: folder)) { error in
            XCTAssertEqual(error as? PlaylistFolderError, .playlistNotFound)
        }

        try db.movePlaylist(id: playlist, toFolder: nil)
        XCTAssertNil(try db.fetchAllPlaylists().first?.folderId)
    }

    func testCreatingWithAndDuplicatingAPlaylistKeepsItsFolder() throws {
        let folder = try XCTUnwrap(try db.createFolder(name: "Road").id)
        let original = try db.createPlaylist(name: "Mix", trackFileURLs: ["a.flac"], folderId: folder)
        XCTAssertEqual(original.folderId, folder)
        let originalID = try XCTUnwrap(original.id)
        let copy = try db.duplicatePlaylist(id: originalID, name: "Mix Copy")
        XCTAssertEqual(copy.folderId, folder)
        let unfiled = try db.createPlaylist(name: "Loose")
        XCTAssertNil(unfiled.folderId)
        XCTAssertThrowsError(try db.createPlaylist(name: "Bad", folderId: 9_999)) { error in
            XCTAssertEqual(error as? PlaylistFolderError, .folderNotFound)
        }
    }

    @MainActor
    func testObservePlaylistsCarriesFolderIDAndRefiresWhenMoved() async throws {
        let folderID = try XCTUnwrap(try db.createFolder(name: "Road").id)
        let playlistID = try XCTUnwrap(try db.createPlaylist(name: "Mix").id)
        let initial = expectation(description: "initial")
        let moved = expectation(description: "moved")
        var seen: [[Int64?]] = []
        let token = db.observePlaylists { records in
            seen.append(records.map(\.folderId))
            if seen.count == 1 { initial.fulfill() }
            if seen.last == [folderID] { moved.fulfill() }
        }
        await fulfillment(of: [initial], timeout: 5)
        XCTAssertEqual(seen.first ?? [], [nil])
        try db.movePlaylist(id: playlistID, toFolder: folderID)
        await fulfillment(of: [moved], timeout: 5)
        token.cancel()
        XCTAssertEqual(seen.last ?? [], [folderID])
    }

    @MainActor
    func testPlaylistSummariesObservationRefiresWhenAFolderChanges() async throws {
        let playlistID = try XCTUnwrap(try db.createPlaylist(name: "Mix").id)
        let folderID = try XCTUnwrap(try db.createFolder(name: "Road").id)
        let moved = expectation(description: "moved")
        let renamed = expectation(description: "renamed")
        var sawMove = false
        var sawRename = false
        let token = db.observePlaylistSummaries { _ in
            if !sawMove,
               (try? self.db.fetchAllPlaylists().first { $0.id == playlistID }?.folderId) == folderID {
                sawMove = true
                moved.fulfill()
            }
            if !sawRename,
               (try? self.db.fetchAllFolders().first { $0.id == folderID }?.name) == "Trip" {
                sawRename = true
                renamed.fulfill()
            }
        }
        try db.movePlaylist(id: playlistID, toFolder: folderID)
        await fulfillment(of: [moved], timeout: 5)
        try db.renameFolder(id: folderID, name: "Trip")
        await fulfillment(of: [renamed], timeout: 5)
        token.cancel()
    }
}
