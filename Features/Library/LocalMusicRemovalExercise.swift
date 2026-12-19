#if DEBUG && (targetEnvironment(simulator) || os(macOS))
import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// Drives removing every song stored on this device end to end on a simulator, or on the Mac only under a throwaway
/// `CFFIXED_USER_HOME`, never a device or a real home, since it deletes the library.
///
/// `--exercise-remove-local-music` waits for the library, puts a theme folder and a local song in a playlist, measures, removes
/// and checks that no song of this device is listed, indexed or on disk, the theme stayed, the playlist kept only its server
/// places, the room came back and a rescan adds nothing; it logs `REMOVE LOCAL MUSIC EXERCISE PASSED` with the time each part
/// took. The crash drill is two launches: `--exercise-remove-local-music-crash` marks a removal, takes one item away and quits
/// as a crash would; `--exercise-remove-local-music-recover` on the next launch checks the load finished it before scanning.
@MainActor
enum LocalMusicRemovalExercise {

    static let launchArgument = "--exercise-remove-local-music"
    static let crashArgument = "--exercise-remove-local-music-crash"
    static let recoverArgument = "--exercise-remove-local-music-recover"

    private struct Failure: Error {
        let step: String
    }

    static func runIfRequested() {
        #if os(macOS)
        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil else { return }
        #endif
        let arguments = CommandLine.arguments
        if arguments.contains(crashArgument) { return runStep("CRASH", stageCrash) }
        if arguments.contains(recoverArgument) { return runStep("RECOVERY", checkRecovery) }
        if arguments.contains(launchArgument) { return runStep("EXERCISE", run) }
    }

    private static func runStep(_ name: String, _ body: @escaping @MainActor () async throws -> Void) {
        Task {
            do {
                try await body()
                MidgarLog.info("REMOVE LOCAL MUSIC \(name) PASSED", category: .content)
            } catch let failure as Failure {
                MidgarLog.error("REMOVE LOCAL MUSIC \(name) FAILED: \(failure.step)", category: .content)
            } catch {
                MidgarLog.error("REMOVE LOCAL MUSIC \(name) FAILED: \(error.localizedDescription)", category: .content)
            }
        }
    }

    private static func run() async throws {
        let database = DatabaseManager.shared
        let root = LibraryPaths.root
        try await waitFor("the library lists songs of this device", timeout: 180) {
            !Library.shared.isLoading && Library.shared.allTracks.contains { $0.fileURL.isFileURL }
        }
        let theme = root.appendingPathComponent("Themes/Exercise", isDirectory: true)
        try FileManager.default.createDirectory(at: theme, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: theme.appendingPathComponent("theme.json"))
        let localCount = try database.fetchAllTrackRelativePaths().count
        let first = try require(Library.shared.allTracks.first { $0.fileURL.isFileURL }, "a song of this device is listed")
        let playlist = try require(try database.createPlaylist(name: "Removal Exercise").id, "the playlist was made")
        try database.addTracksToPlaylist(playlistId: playlist, trackFileURLs: [LibraryPaths.relativePath(of: first.fileURL)])
        AudioPlayer.shared.play([first], startingAt: 0)

        var clock = DispatchTime.now().uptimeNanoseconds
        LocalMusicRemoval.shared.reset()
        await LocalMusicRemoval.shared.prepare()
        let measured = elapsed(since: &clock)
        guard case .ready(let inventory) = LocalMusicRemoval.shared.phase else { throw Failure(step: "the measure is ready") }
        try expect(inventory.songs == localCount, "the measure counts \(localCount) songs (\(inventory.songs))")
        try expect(inventory.bytes > 0 && !inventory.removals.isEmpty, "the measure found the files")
        try expect(!inventory.removals.contains("Themes"), "the themes are not measured")

        let summary = try require(await LocalMusicRemoval.shared.start(inventory, includingDownloads: false), "the removal ran")
        let removed = elapsed(since: &clock)
        try expect(summary.failed == 0, "every item left (\(summary.failed) failed: \(summary.failure ?? ""))")
        try expect(!Library.shared.allTracks.contains { $0.fileURL.isFileURL }, "no song of this device is listed")
        try expect(try database.fetchAllTrackRelativePaths().isEmpty, "no song of this device is indexed")
        try expect(LocalMusicRemovalFiles.audioPaths(under: root).isEmpty, "no song is on disk")
        try expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["Themes"], "only the themes stay in the folder")
        try expect(FileManager.default.fileExists(atPath: theme.appendingPathComponent("theme.json").path), "the theme stayed")
        try expect(try database.fetchPlaylistTracks(playlistId: playlist).isEmpty, "the playlist lost its local place")
        try expect(AudioPlayer.shared.currentTrack == nil, "the player let go of the removed song")
        try expect(!LocalMusicRemovalFiles.isPending, "the marker is cleared")

        try await waitFor("the room came back", timeout: 30) {
            if case .finished(let shown) = LocalMusicRemoval.shared.phase { return !shown.freeing }
            return false
        }
        let freed = elapsed(since: &clock)
        let held = (try? FileManager.default.contentsOfDirectory(atPath: LocalMusicRemovalFiles.holdingRoot.path)) ?? []
        try expect(held.isEmpty, "nothing is held (\(held.count))")
        await Library.shared.reload()
        try expect(try database.fetchAllTrackRelativePaths().isEmpty, "a rescan adds nothing back")
        try? database.deletePlaylist(id: playlist)
        try? FileManager.default.removeItem(at: theme)
        MidgarLog.info(
            "Remove local music exercise: \(localCount) songs, \(inventory.bytes) bytes, measured in \(measured) ms, removed in \(removed) ms, room back after \(freed) ms more",
            category: .performance
        )
    }

    private static func stageCrash() async throws {
        try await waitFor("the library lists songs of this device", timeout: 180) {
            !Library.shared.isLoading && Library.shared.allTracks.contains { $0.fileURL.isFileURL }
        }
        let root = LibraryPaths.root
        let removals = LocalMusicSweep.plan(
            LocalMusicRemovalFiles.entries(of: root, walkingFolders: false), ownsFolder: true, audioExtensions: Library.audioExtensions
        )
        try expect(removals.count > 1, "the folder holds more than one item (\(removals.count))")
        LocalMusicRemovalFiles.markPending()
        let (outcome, _) = LocalMusicRemovalFiles.stash(Array(removals.prefix(1)), under: root)
        try expect(outcome.removed == 1, "one item left before the crash")
        MidgarLog.info("REMOVE LOCAL MUSIC CRASH PASSED", category: .content)
        exit(0)
    }

    private static func checkRecovery() async throws {
        try await waitFor("the library settles", timeout: 180) { !Library.shared.isLoading && !Library.shared.isRestoringIndexedLibrary }
        try expect(!LocalMusicRemovalFiles.isPending, "the marker is cleared")
        try expect(LocalMusicRemovalFiles.audioPaths(under: LibraryPaths.root).isEmpty, "no song is on disk")
        try expect(try DatabaseManager.shared.fetchAllTrackRelativePaths().isEmpty, "no song of this device is indexed")
        try expect(!Library.shared.allTracks.contains { $0.fileURL.isFileURL }, "no song of this device is listed")
        try await waitFor("nothing is held", timeout: 30) {
            ((try? FileManager.default.contentsOfDirectory(atPath: LocalMusicRemovalFiles.holdingRoot.path)) ?? []).isEmpty
        }
    }

    private static func elapsed(since clock: inout UInt64) -> UInt64 {
        let now = DispatchTime.now().uptimeNanoseconds
        defer { clock = now }
        return (now - clock) / 1_000_000
    }

    private static func waitFor(_ what: String, timeout: TimeInterval = 60, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { throw Failure(step: what) }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    private static func expect(_ condition: Bool, _ what: String) throws {
        guard condition else { throw Failure(step: what) }
    }

    private static func require<T>(_ value: T?, _ what: String) throws -> T {
        guard let value else { throw Failure(step: what) }
        return value
    }
}
#endif
