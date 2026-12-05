import MidgarCore
#if DEBUG && targetEnvironment(simulator)
import FlaccyCore
import Foundation

/// Drives the receiver's delivery logic with synthesized files, because the
/// simulator pair does not carry WatchConnectivity file transfers. Logs PASS or
/// FAIL per expectation: a delivered file lands and is reported, a re-encode
/// replaces its original under another extension, a file of the wrong size or
/// on an unsafe path is refused, and removal by stem empties the folder.
/// Launch with `--exercise-receive`; read the app log afterwards.
nonisolated enum WatchReceiveExercise {

    static let launchArgument = "--exercise-receive"

    private static let folder = "Exercise Artist/Exercise Album"

    static func runIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains(launchArgument) else { return }
        Task.detached { run() }
    }

    private static func run() {
        let receiver = WatchSyncReceiver.shared
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("receive-exercise", isDirectory: true)
        try? FileManager.default.removeItem(at: staging)
        try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let lossless = "\(folder)/01 Song.flac"
        let encoded = "\(folder)/01 Song.m4a"

        deliver(receiver, staging: staging, path: lossless, bytes: 4_096, declared: 4_096)
        report("a delivered file is reported in the heartbeat", paths(receiver).contains(lossless))
        report("a delivered file is on disk", exists(lossless))

        deliver(receiver, staging: staging, path: encoded, bytes: 1_024, declared: 1_024)
        report("the re-encode is reported", paths(receiver).contains(encoded))
        report("the original under another extension is gone from the heartbeat", !paths(receiver).contains(lossless))
        report("the original under another extension is gone from disk", !exists(lossless) && exists(encoded))

        deliver(receiver, staging: staging, path: "\(folder)/02 Other.m4a", bytes: 2_048, declared: 9_999)
        report("a file of the wrong size is refused", !exists("\(folder)/02 Other.m4a"))
        report("the refusal is reported as a write failure", receiver.exerciseHeartbeat()[SyncKeys.lastErrorReason] as? String == StoreFailureReason.writeFailed.rawValue)

        deliver(receiver, staging: staging, path: "../Escape.m4a", bytes: 512, declared: 512)
        report("a path that climbs out of the library is refused", !FileManager.default.fileExists(atPath: documents.deletingLastPathComponent().appendingPathComponent("Escape.m4a").path))

        deliver(receiver, staging: staging, path: encoded, bytes: 2_000, declared: 2_000)
        report("a second delivery replaces the file in place", size(encoded) == 2_000 && paths(receiver).filter { $0 == encoded }.count == 1)
        report("a good delivery clears the error", receiver.exerciseHeartbeat()[SyncKeys.lastErrorReason] == nil)
        report("the heartbeat reports used and total bytes", (receiver.exerciseHeartbeat()[SyncKeys.usedBytes] as? Int64 ?? 0) >= 2_000 && (receiver.exerciseHeartbeat()[SyncKeys.totalBytes] as? Int64 ?? 0) > 0)

        exerciseCatalog(receiver, staging: staging)

        receiver.exerciseCommand([SyncKeys.command: SyncKeys.commandRemove, SyncKeys.removePaths: ["\(folder)/01 Song"]])
        report("the phone removes a track by stem", !exists(encoded) && !paths(receiver).contains(encoded))
        try? FileManager.default.removeItem(at: documents.appendingPathComponent("Exercise Artist"))
        try? FileManager.default.removeItem(at: staging)
        MidgarLog.info("WatchReceiveExercise finished", category: .connectivity)
    }

    /// The phone's catalog arrives as a file of its own: it is kept outside the library, reported by digest in the
    /// heartbeat, handed to the screens with its details, levels and playlists, and a file that is not a catalog
    /// leaves the kept one alone.
    private static func exerciseCatalog(_ receiver: WatchSyncReceiver, staging: URL) {
        let stem = "\(folder)/01 Song"
        let catalog = WatchCatalog(
            details: [stem: .init(
                title: "Edited On iPhone", artist: "Exercise Artist", album: "Exercise Album", albumArtist: nil, trackNumber: 4,
                genre: "Hip-Hop; Exercise Funk"
            )],
            levels: [stem: -60],
            playlists: [.init(id: "s1", name: "Exercise Smart", isSmart: true, stems: [stem, "\(folder)/Missing"])],
            times: [stem: SongTimes(startMs: 2_000, stopMs: 8_000)]
        )
        let data = catalog.encoded()
        let source = staging.appendingPathComponent(UUID().uuidString)
        FileManager.default.createFile(atPath: source.path, contents: data)
        receiver.exerciseStore(fileURL: source, metadata: WatchCatalogTransfer.metadata)
        let digest = WatchCatalog.digest(of: data)
        report("the catalog is reported by digest in the heartbeat", receiver.exerciseHeartbeat()[SyncKeys.catalogDigest] as? String == digest)
        report("the catalog is kept outside the library", WatchCatalogStore.stored()?.catalog == catalog && !paths(receiver).contains { $0.hasSuffix(".json") })
        Thread.sleep(forTimeInterval: 0.5)
        let shown = DispatchQueue.main.sync { MainActor.assumeIsolated { WatchCatalogStore.shared.catalog } }
        report("the catalog reaches the screens", shown == catalog)
        let item = MediaItem(relativePath: "\(stem).m4a", title: "Tagged", artist: "Tag", albumTitle: "Tag", trackNumber: 1, duration: 10)
        report("an edited title shows over the file's tag", shown.applyingDetails(to: [item]).first?.title == "Edited On iPhone")
        report("the song plays 6 dB down", abs(WatchCatalog.attenuation(tenths: shown.level(forPath: item.relativePath)) - 0.501) < 0.001)
        report("a smart playlist shows only the songs on the watch", shown.resolvedPlaylists(in: [item]).map(\.items.count) == [1])
        report("the song starts at 0:02 and stops at 0:08", shown.times(forPath: item.relativePath) == SongTimes(startMs: 2_000, stopMs: 8_000))
        let album = MediaAlbum(title: "Exercise Album", artist: "Exercise Artist", items: [item])
        let tag = shown.genre(forPath: item.relativePath)
        let shelves = DispatchQueue.main.sync {
            MainActor.assumeIsolated { GenreShelf.shelves(from: [album], tags: tag.map { [album.id: $0] } ?? [:]) }
        }
        report("the album sits under Exercise Funk and Hip-Hop", shelves.map(\.name) == ["Exercise Funk", "Hip-Hop"])

        let junk = staging.appendingPathComponent(UUID().uuidString)
        FileManager.default.createFile(atPath: junk.path, contents: Data("not a catalog".utf8))
        receiver.exerciseStore(fileURL: junk, metadata: WatchCatalogTransfer.metadata)
        report("a broken catalog leaves the kept one in place", receiver.exerciseHeartbeat()[SyncKeys.catalogDigest] as? String == digest && WatchCatalogStore.stored()?.catalog == catalog)
    }

    private static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private static func deliver(_ receiver: WatchSyncReceiver, staging: URL, path: String, bytes: Int, declared: Int) {
        let source = staging.appendingPathComponent(UUID().uuidString)
        FileManager.default.createFile(atPath: source.path, contents: Data(repeating: 7, count: bytes))
        let metadata = TransferMetadata(relativePath: path, title: "t", artist: "a", album: "b", trackNumber: 1, duration: 10, bytes: Int64(declared))
        receiver.exerciseStore(fileURL: source, metadata: metadata.dictionary)
    }

    private static func paths(_ receiver: WatchSyncReceiver) -> [String] {
        receiver.exerciseHeartbeat()[SyncKeys.syncedPaths] as? [String] ?? []
    }

    private static func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: documents.appendingPathComponent(path).path)
    }

    private static func size(_ path: String) -> Int {
        (try? documents.appendingPathComponent(path).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    private static func report(_ expectation: String, _ passed: Bool) {
        MidgarLog.info("WatchReceiveExercise \(passed ? "PASS" : "FAIL"): \(expectation)", category: .connectivity)
    }
}
#endif
