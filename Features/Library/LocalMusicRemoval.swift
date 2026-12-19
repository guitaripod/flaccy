import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore
#if canImport(UIKit)
import UIKit
#endif
#if os(macOS)
import FlaccyServerEmbed
#endif

/// What removing every song stored on this device would do: the songs and the room they take, the items that leave the
/// library folder, the downloads of server songs that could go too, and how much of it a server already holds.
nonisolated struct LocalMusicInventory: Equatable, Sendable {

    /// The server holding the most of these songs, from the same pairing a move to it would use.
    struct ServerCover: Equatable, Sendable {
        let serverID: String
        let serverName: String
        let songs: Int
        let onlyHere: Int
    }

    let songs: Int
    let bytes: Int64
    let removals: [String]
    let toTrash: Bool
    let downloadSongs: Int
    let downloadBytes: Int64
    let cover: ServerCover?

    var isEmpty: Bool { songs == 0 && removals.isEmpty && downloadSongs == 0 }
    var holdsLocalMusic: Bool { songs > 0 || !removals.isEmpty }
}

/// What a removal did, for the closing words.
nonisolated struct LocalMusicRemovalSummary: Equatable, Sendable {
    let songs: Int
    let bytes: Int64
    let toTrash: Bool
    let downloadSongs: Int
    let downloadBytes: Int64
    let failed: Int
    let failure: String?
    /// True while the space the songs took is still being given back in the background.
    var freeing: Bool
}

/// Removes every song stored on this device in one deterministic pass, on iPhone, iPad and the Mac.
///
/// The library stops scanning while it runs. The player lets go of those songs, a move to a server that had not finished
/// with its files finishes first (so songs kept as downloads stay), then the files leave the library folder in one rename per
/// top-level item (to the Trash for a folder the person chose on the Mac), the database forgets the songs in one
/// transaction, and the library reloads, empty of them, before the space comes back in the background. Songs on servers,
/// playlists, listening history and settings stay. A run a crash cut short finishes at the next library load.
@MainActor
final class LocalMusicRemoval {

    static let shared = LocalMusicRemoval()
    static let didChange = Notification.Name("LocalMusicRemovalDidChange")

    enum Phase: Equatable {
        case idle
        case checking
        case ready(LocalMusicInventory)
        case unavailable(String)
        case removing
        case finished(LocalMusicRemovalSummary)
        case failed(LocalMusicRemovalSummary)
    }

    private(set) var phase: Phase = .idle
    private var check: UUID?

    var isRemoving: Bool { phase == .removing }

    /// Measures what a removal would do. An inventory already on screen stays while it is measured again.
    func prepare() async {
        if isRemoving { return }
        if let reason = unavailableReason() {
            set(.unavailable(reason))
            return
        }
        let token = UUID()
        check = token
        if case .ready = phase {} else { set(.checking) }
        let inventory = await Self.measure()
        guard check == token, !isRemoving else { return }
        check = nil
        set(.ready(inventory))
    }

    /// Removes what `inventory` measured, and the downloads of server songs too when asked. Returns nil when it could not start.
    @discardableResult
    func start(_ inventory: LocalMusicInventory, includingDownloads: Bool) async -> LocalMusicRemovalSummary? {
        guard !isRemoving else { return nil }
        if let reason = unavailableReason() {
            set(.unavailable(reason))
            return nil
        }
        check = nil
        set(.removing)
        let finishBackgroundTask = Self.beginBackgroundTask()
        defer { finishBackgroundTask() }
        let began = DispatchTime.now().uptimeNanoseconds
        MidgarLog.info("Removing \(inventory.songs) songs stored on this device (\(inventory.removals.count) items, \(inventory.bytes) bytes, downloads too: \(includingDownloads))", category: .content)

        await EnrichmentCoordinator.shared.hold()
        let localURLs = Set(Library.shared.allTracks.map(\.fileURL).filter(\.isFileURL))
        AudioPlayer.shared.handleDeletedTracks(localURLs)
        await ServerMoveService.shared.finishMovedFiles()

        let files = await Library.shared.withReloadsHeld {
            await Self.removeFiles(inventory)
        }
        LovedTracksService.shared.reloadFromDatabase()
        await EnrichmentCoordinator.shared.release()

        var downloads = (songs: 0, bytes: Int64(0))
        if includingDownloads, inventory.downloadSongs > 0 {
            downloads = await RemoteDownloads.removeAll()
        }
        let milliseconds = (DispatchTime.now().uptimeNanoseconds - began) / 1_000_000
        MidgarLog.info("Removed \(files.removed) items in \(milliseconds) ms, \(files.failed) failed; downloads removed: \(downloads.songs)", category: .content)

        var summary = LocalMusicRemovalSummary(
            songs: inventory.songs, bytes: inventory.bytes, toTrash: inventory.toTrash,
            downloadSongs: downloads.songs, downloadBytes: downloads.bytes,
            failed: files.failed, failure: files.firstFailure, freeing: !inventory.toTrash
        )
        guard files.failed == 0 else {
            summary.freeing = false
            set(.failed(summary))
            purgeInBackground(summary: nil)
            return summary
        }
        set(.finished(summary))
        purgeInBackground(summary: summary)
        return summary
    }

    /// Forgets a finished, failed or measured removal, so the next sheet measures afresh.
    func reset() {
        guard !isRemoving else { return }
        check = nil
        phase = .idle
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    private func purgeInBackground(summary: LocalMusicRemovalSummary?) {
        Task.detached(priority: .utility) {
            LocalMusicRemovalFiles.purgeHolding()
            await MainActor.run {
                guard var summary, case .finished(let shown) = LocalMusicRemoval.shared.phase, shown == summary else { return }
                summary.freeing = false
                LocalMusicRemoval.shared.set(.finished(summary))
            }
        }
    }

    private func set(_ phase: Phase) {
        self.phase = phase
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    private func unavailableReason() -> String? {
        if Library.shared.isImporting { return LocalMusicRemovalCopy.importing }
        if ServerMoveService.shared.isMoving { return LocalMusicRemovalCopy.moving }
        #if os(macOS)
        if MacLibrarySharing.shared.isEnabled { return LocalMusicRemovalCopy.sharingMac }
        if LibraryRoot.shared.isFallbackActive { return LocalMusicRemovalCopy.folderOffline }
        #endif
        return nil
    }

    /// Whether the library folder is the app's own, whose every item may go, or one the person chose, which gives up only music.
    nonisolated static var ownsLibraryFolder: Bool {
        #if os(macOS)
        LibraryRoot.shared.isUsingDefaultRoot
        #else
        true
        #endif
    }

    nonisolated private static func measure() async -> LocalMusicInventory {
        async let cover = bestServerCover()
        async let local = Task.detached(priority: .userInitiated) { () -> (songs: Int, removals: [String], bytes: Int64, owns: Bool) in
            let root = LibraryPaths.root
            let owns = ownsLibraryFolder
            let removals = LocalMusicSweep.plan(
                LocalMusicRemovalFiles.entries(of: root, walkingFolders: !owns),
                ownsFolder: owns, audioExtensions: Library.audioExtensions
            )
            let bytes = LocalMusicRemovalFiles.bytes(of: removals, under: root)
                + LocalMusicRemovalFiles.allocatedSize(of: PreviousVersions.folder)
            let songs = (try? DatabaseManager.shared.fetchAllTrackRelativePaths().count) ?? 0
            return (songs, removals, bytes, owns)
        }.value
        async let downloads = Task.detached(priority: .userInitiated) { RemoteDownloads.usage() }.value
        let measured = await local
        let usage = await downloads
        return LocalMusicInventory(
            songs: measured.songs, bytes: measured.bytes, removals: measured.removals, toTrash: !measured.owns,
            downloadSongs: usage.songs, downloadBytes: usage.bytes, cover: await cover
        )
    }

    /// The server that holds the most of the songs here, paired the way a move pairs them, without syncing anything.
    nonisolated private static func bestServerCover() async -> LocalMusicInventory.ServerCover? {
        let servers = (try? DatabaseManager.shared.fetchRemoteServers()) ?? []
        var best: LocalMusicInventory.ServerCover?
        for server in servers {
            guard let offer = try? await ServerMoveService.offer(serverID: server.id, name: server.name) else { continue }
            let covered = offer.songs + offer.duplicates.count
            guard covered > 0, covered > (best?.songs ?? 0) else { continue }
            best = LocalMusicInventory.ServerCover(serverID: server.id, serverName: server.name, songs: covered, onlyHere: offer.staying)
        }
        return best
    }

    /// The file step and the database step, run while the library holds its scans. The marker spans both, so a crash between
    /// them leaves a removal that the next library load finishes.
    nonisolated private static func removeFiles(_ inventory: LocalMusicInventory) async -> LocalMusicFileOutcome {
        await Task.detached(priority: .userInitiated) {
            LocalMusicRemovalFiles.markPending()
            let outcome = remove(inventory.removals, toTrash: inventory.toTrash)
            finishDatabaseStep()
            return outcome
        }.value
    }

    nonisolated private static func remove(_ removals: [String], toTrash: Bool) -> LocalMusicFileOutcome {
        let root = LibraryPaths.root
        guard toTrash else {
            return LocalMusicRemovalFiles.stash(removals, under: root, extra: [PreviousVersions.folder]).outcome
        }
        _ = LocalMusicRemovalFiles.stash([], under: root, extra: [PreviousVersions.folder])
        return LocalMusicRemovalFiles.trash(removals, under: root)
    }

    /// Finishes a removal the app stopped in the middle of, before the library restores or scans: the person asked for every
    /// song here to go, so the folder is planned again and what is still in it leaves, then the database forgets the songs. The
    /// held files are deleted by the first load's background purge. Returns whether there was one to finish.
    @discardableResult
    nonisolated static func finishInterrupted() -> Bool {
        guard LocalMusicRemovalFiles.isPending else { return false }
        #if os(macOS)
        guard !LibraryRoot.shared.isFallbackActive else { return false }
        #endif
        let owns = ownsLibraryFolder
        let removals = LocalMusicSweep.plan(
            LocalMusicRemovalFiles.entries(of: LibraryPaths.root, walkingFolders: !owns),
            ownsFolder: owns, audioExtensions: Library.audioExtensions
        )
        let outcome = remove(removals, toTrash: !owns)
        MidgarLog.notice("Finished a removal of the music on this device that stopped midway: \(outcome.removed) items, \(outcome.failed) failed", category: .content)
        finishDatabaseStep()
        return true
    }

    /// Lets the database forget every song stored on this device whose file is gone, and clears the marker.
    nonisolated static func finishDatabaseStep() {
        let remaining = LocalMusicRemovalFiles.audioPaths(under: LibraryPaths.root)
        do {
            let removed = try DatabaseManager.shared.deleteLocalTracks(keeping: remaining)
            LocalMusicRemovalFiles.clearPending()
            MidgarLog.info("Forgot \(removed) songs stored on this device, \(remaining.count) still on disk", category: .database)
        } catch {
            MidgarLog.error("Could not forget the removed songs, the next library load tries again: \(error.localizedDescription)", category: .database)
        }
    }

    private static func beginBackgroundTask() -> @MainActor () -> Void {
        #if canImport(UIKit)
        var identifier = UIBackgroundTaskIdentifier.invalid
        identifier = UIApplication.shared.beginBackgroundTask(withName: "LocalMusicRemoval") {
            UIApplication.shared.endBackgroundTask(identifier)
            identifier = .invalid
        }
        return {
            guard identifier != .invalid else { return }
            UIApplication.shared.endBackgroundTask(identifier)
            identifier = .invalid
        }
        #else
        return {}
        #endif
    }
}
