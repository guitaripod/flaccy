import FlaccyCore
import FlaccyEngine
import XCTest
@testable import flaccy

nonisolated final class LocalMusicRemovalTests: XCTestCase {

    private var directory: URL!
    private let audio = Library.audioExtensions

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("flaccy-removal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testAnOwnedFolderGivesUpEveryItemButTheThemesInNameOrder() {
        let entries: [LocalMusicSweep.Entry] = [
            .folder("Themes", ["Neon/theme.json"]),
            .folder("Radiohead", []),
            .file("loose.flac"),
            .folder("Inbox", []),
            .file("notes.pdf"),
        ]

        let plan = LocalMusicSweep.plan(entries, ownsFolder: true, audioExtensions: audio)

        XCTAssertEqual(plan, ["Inbox", "Radiohead", "loose.flac", "notes.pdf"])
    }

    func testAChosenFolderGivesUpWholeAlbumsAndOnlyTheSongsOfAMixedFolder() {
        let entries: [LocalMusicSweep.Entry] = [
            .folder("Album", ["01 Intro.flac", "02 Song.FLAC", "02 Song.lrc", "cover.jpg", "rip.log", ".DS_Store", "Disc 2/01 B.m4a"]),
            .folder("Mixed", ["a.mp3", "a.lrc", "b.lrc", "tax return.xlsx", "sub/c.flac"]),
            .folder("Photos", ["beach.jpg", "notes.txt"]),
            .file("single.mp3"),
            .file("single.lrc"),
            .file("other.lrc"),
            .file("Budget.numbers"),
        ]

        let plan = LocalMusicSweep.plan(entries, ownsFolder: false, audioExtensions: audio)

        XCTAssertEqual(plan, ["Album", "Mixed/a.lrc", "Mixed/a.mp3", "Mixed/sub/c.flac", "single.lrc", "single.mp3"])
    }

    func testAChosenFolderWithoutASongGivesUpNothing() {
        let entries: [LocalMusicSweep.Entry] = [.folder("Scans", ["a.pdf"]), .file("cover.jpg"), .folder("Empty", [])]

        XCTAssertEqual(LocalMusicSweep.plan(entries, ownsFolder: false, audioExtensions: audio), [])
    }

    func testTheListingOfAFolderSeesHiddenPartFilesAndNestedSongs() throws {
        let root = try makeLibrary(["A/01.flac", "A/.02.flac.flaccy-part", "A/B/03.mp3", "top.m4a"])

        let entries = LocalMusicRemovalFiles.entries(of: root, walkingFolders: true)

        XCTAssertEqual(entries.map(\.name).sorted(), ["A", "top.m4a"])
        XCTAssertEqual(Set(entries.first { $0.name == "A" }?.files ?? []), ["01.flac", ".02.flac.flaccy-part", "B/03.mp3"])
        XCTAssertEqual(LocalMusicRemovalFiles.entries(of: root, walkingFolders: false).first { $0.name == "A" }?.files, [])
    }

    func testStashingEmptiesTheFolderAtOnceAndPurgingGivesTheRoomBack() throws {
        let root = try makeLibrary(["Artist/Album/01.flac", "Artist/Album/02.flac", "Themes/mine.json", "loose.mp3"])
        let plan = LocalMusicSweep.plan(LocalMusicRemovalFiles.entries(of: root, walkingFolders: false), ownsFolder: true, audioExtensions: audio)
        XCTAssertGreaterThan(LocalMusicRemovalFiles.bytes(of: plan, under: root), 0)

        let (outcome, holding) = LocalMusicRemovalFiles.stash(plan, under: root)

        XCTAssertEqual(outcome, LocalMusicFileOutcome(removed: 2, failed: 0, firstFailure: nil))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["Themes"])
        XCTAssertTrue(LocalMusicRemovalFiles.audioPaths(under: root).isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: holding.path).count, 2)

        LocalMusicRemovalFiles.purgeHolding()

        XCTAssertFalse(FileManager.default.fileExists(atPath: holding.path))
    }

    func testAnItemThatCannotLeaveIsCountedAndTheRestStillGo() throws {
        let root = try makeLibrary(["a.flac", "b.flac"])

        let (outcome, _) = LocalMusicRemovalFiles.stash(["a.flac", "missing.flac", "b.flac"], under: root)
        LocalMusicRemovalFiles.purgeHolding()

        XCTAssertEqual(outcome.removed, 2)
        XCTAssertEqual(outcome.failed, 1)
        XCTAssertNotNil(outcome.firstFailure)
        XCTAssertTrue(LocalMusicRemovalFiles.audioPaths(under: root).isEmpty)
    }

    func testThePendingMarkerSpansARemoval() {
        LocalMusicRemovalFiles.markPending()
        XCTAssertTrue(LocalMusicRemovalFiles.isPending)
        LocalMusicRemovalFiles.clearPending()
        XCTAssertFalse(LocalMusicRemovalFiles.isPending)
    }

    func testTheDatabaseForgetsEverySongStoredHereAndKeepsTheServersSongs() throws {
        let manager = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
        try manager.insertTracks([localRow("Music/a.flac"), localRow("Music/b.flac"), localRow("Music/kept.flac")])
        try manager.applyRemoteCatalog(RemoteCatalogChange(
            serverID: "srv", inserts: [(songID: "s1", facts: facts())], updates: [], newVersions: [], removedSongIDs: [], now: Date()
        ))
        let remotePath = RemoteTrackPath(serverID: "srv", songID: "s1").path
        let playlistID = try XCTUnwrap(try manager.createPlaylist(name: "Mix").id)
        try manager.addTracksToPlaylist(playlistId: playlistID, trackFileURLs: ["Music/a.flac", remotePath, "Music/kept.flac"])
        try manager.upsertPreviousVersion(PreviousVersionRecord(trackFileURL: "Music/a.flac", storedPath: "Music/a.flac", movedAt: Date()))
        try manager.setPreferredSongVersion(workKey: "work", fileURL: "Music/b.flac")

        let removed = try manager.deleteLocalTracks(keeping: ["Music/kept.flac"])

        XCTAssertEqual(removed, 2)
        XCTAssertEqual(try manager.fetchAllTrackRelativePaths(), ["Music/kept.flac"])
        XCTAssertEqual(try manager.fetchRemoteTrackPaths(serverID: "srv"), [remotePath])
        XCTAssertEqual(try manager.fetchPlaylistTracks(playlistId: playlistID).map(\.trackFileURL), [remotePath, "Music/kept.flac"])
        XCTAssertNil(try manager.fetchPreviousVersion(trackFileURL: "Music/a.flac"))
        XCTAssertTrue(try manager.preferredSongVersions().isEmpty)
        XCTAssertTrue(try manager.pendingServerMoves().isEmpty)

        XCTAssertEqual(try manager.deleteLocalTracks(), 1)
        XCTAssertTrue(try manager.fetchAllTrackRelativePaths().isEmpty)
        XCTAssertEqual(try manager.fetchRemoteTrackPaths(serverID: "srv"), [remotePath])
    }

    func testTheClosingWordsSayWhereTheRoomWent() {
        var summary = LocalMusicRemovalSummary(
            songs: 3, bytes: 3_000_000, toTrash: false, downloadSongs: 2, downloadBytes: 1_000_000, failed: 0, failure: nil, freeing: true
        )
        XCTAssertEqual(LocalMusicRemovalCopy.summaryLines(summary).count, 2)
        XCTAssertEqual(LocalMusicRemovalCopy.summaryLines(summary).first, LocalMusicRemovalCopy.freeing(bytes: 3_000_000))
        summary.freeing = false
        XCTAssertEqual(LocalMusicRemovalCopy.summaryLines(summary).first, LocalMusicRemovalCopy.freed(bytes: 3_000_000))

        let downloadsOnly = LocalMusicRemovalSummary(
            songs: 0, bytes: 0, toTrash: false, downloadSongs: 2, downloadBytes: 1_000_000, failed: 0, failure: nil, freeing: false
        )
        XCTAssertEqual(LocalMusicRemovalCopy.finishedHeading(downloadsOnly), RemoteCopy.downloadsRemoved(songs: 2, bytes: 1_000_000))
        XCTAssertTrue(LocalMusicRemovalCopy.summaryLines(downloadsOnly).isEmpty)
    }

    private func makeLibrary(_ paths: [String]) throws -> URL {
        let root = directory.appendingPathComponent("Library", isDirectory: true)
        for path in paths {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 7, count: 4_096).write(to: file)
        }
        return root
    }

    private func localRow(_ path: String) -> TrackRecord {
        TrackRecord(
            fileURL: path, title: "Local", artist: "Artist", albumTitle: "Local Album", trackNumber: 1, duration: 100,
            dateAdded: Date(), playCount: 0, aiAnalyzed: false
        )
    }

    private func facts() -> RemoteSongFacts {
        RemoteSongFacts(
            title: "Song", artist: "Artist", albumTitle: "Album", albumArtist: nil, trackNumber: 1, duration: 20,
            suffix: "flac", size: 1_000, coverArt: nil, albumId: "al1", codec: "FLAC", bitDepth: 16, sampleRate: 44_100,
            channels: 2, fingerprint: nil
        )
    }
}
