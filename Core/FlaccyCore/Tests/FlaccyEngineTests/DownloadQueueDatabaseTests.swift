import FlaccyCore
import GRDB
import XCTest
@testable import FlaccyEngine

/// The downloads still to come, written down so they carry on after the app closes.
final class DownloadQueueDatabaseTests: XCTestCase {

    private var directory: URL!
    private var db: DatabaseManager!
    private let server = "srv"

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-download-queue-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try open()
        try db.saveRemoteServer(RemoteServerRecord(
            id: server, name: "arch", baseURL: "http://arch:4545", username: "", authKind: .apiKey, addedAt: Date()
        ))
        for song in ["a", "b", "c"] { try insert(song) }
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func open() throws -> DatabaseManager {
        try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    private func path(_ song: String) -> String {
        RemoteTrackPath(serverID: server, songID: song).path
    }

    private func insert(_ song: String) throws {
        try db.insertTrack(TrackRecord(
            fileURL: path(song), title: song, artist: "Artist", albumTitle: "Album", trackNumber: 1, duration: 240,
            dateAdded: Date(), playCount: 0, aiAnalyzed: true, remoteServer: server, remoteSuffix: "flac", remoteSize: 30_000_000
        ))
    }

    func testTheQueueSurvivesClosingTheApp() throws {
        try db.enqueueDownloads(paths: [path("c"), path("a")])
        try db.enqueueDownloads(paths: [path("a"), path("b")])
        db = nil
        db = try open()
        XCTAssertEqual(try db.fetchQueuedDownloads(), [path("c"), path("a"), path("b")])
        try db.dequeueDownloads(paths: [path("a")])
        XCTAssertEqual(try db.fetchQueuedDownloads(), [path("c"), path("b")])
        try db.enqueueDownloads(paths: [path("a")])
        XCTAssertEqual(try db.fetchQueuedDownloads(), [path("c"), path("b"), path("a")])
    }

    func testSongsThatLeaveTheLibraryLeaveTheQueue() throws {
        try db.enqueueDownloads(paths: [path("a"), path("unknown"), path("b")])
        XCTAssertEqual(try db.fetchQueuedDownloads(), [path("a"), path("b")])
        try db.deleteRemoteTracks(serverID: server)
        for song in ["a", "b", "c"] { try insert(song) }
        XCTAssertEqual(try db.fetchQueuedDownloads(), [])
        try db.enqueueDownloads(paths: [path("a")])
        try db.deleteRemoteServer(id: server)
        XCTAssertEqual(try db.fetchQueuedDownloads(), [])
    }

    func testAWriteWaitsForSomethingElseReadingTheFile() throws {
        let other = try DatabaseQueue(path: directory.appendingPathComponent("library.sqlite").path)
        let holding = expectation(description: "the file is held")
        let released = expectation(description: "the file is let go")
        Thread.detachNewThread {
            try? other.inTransaction(.exclusive) { _ in
                holding.fulfill()
                Thread.sleep(forTimeInterval: 0.3)
                return .commit
            }
            released.fulfill()
        }
        wait(for: [holding], timeout: 5)
        try db.setRemotePinned(paths: [path("a")], pinned: true)
        wait(for: [released], timeout: 5)
        XCTAssertEqual(try db.fetchPinnedRemotePaths(), [path("a")])
    }

    func testTheExpectedSizeFollowsTheQuality() throws {
        let paths = [path("a"), path("b"), path("unknown")]
        XCTAssertEqual(try db.expectedDownloadBytes(of: paths, quality: .original), 60_000_000)
        XCTAssertEqual(try db.expectedDownloadBytes(of: paths, quality: .aac256), 15_360_000)
    }
}
