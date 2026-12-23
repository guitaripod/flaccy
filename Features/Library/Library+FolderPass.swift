import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// Keeping the index level with the folder while the app is running and somebody may be copying songs into it.
extension Library {

    /// How long a new file must have been left alone before it is read while others are still arriving.
    nonisolated private static let settleInterval: TimeInterval = 10
    /// How long the lookups and the end of a first run wait for the last song of a copy. A program may be writing songs into
    /// the folder day and night.
    private static let longestCopyAwaited: Duration = .seconds(60 * 60)

    /// Whether songs are being copied into the folder, some of them still to be read.
    var isReceivingSongs: Bool {
        receivingSince.map { $0.duration(to: .now) < Self.longestCopyAwaited } ?? false
    }

    func noteReceivingSongs(_ isReceiving: Bool) {
        receivingSince = isReceiving ? receivingSince ?? .now : nil
    }

    nonisolated private enum FolderComparison: Sendable {
        case unread
        case inSync(indexedOnDisk: Set<String>, pictures: [String: [String]])
        case changed(LibraryFolderListing.Changes)
    }

    /// Brings the index level with the folder after the app has been running:
    /// songs copied in over a cable, from the Files app or from a computer, and
    /// songs removed the same way. It looks first and says nothing when the
    /// folder and the index agree, so a screen is never told about a scan that
    /// found nothing; only a difference starts a full `reload()`. A difference
    /// that a reload could not settle is not reloaded again until it changes.
    /// A file written a moment ago is left for the next look, since a copy
    /// still arriving would be indexed half read, and the songs that came before
    /// it are listed meanwhile: a library takes minutes over a cable.
    /// `checkingVersions` also runs the revision pass, for a song replaced in
    /// place. A picture put beside songs that are already here is looked at for
    /// their cover.
    func rescanIfFolderChanged(checkingVersions: Bool) async {
        guard hasSettledFirstLoad, !isScanning, !isImporting else { return }
        let hasReceived = isReceivingSongs
        switch await compareFolderWithIndex() {
        case .unread:
            return
        case .inSync(let indexedOnDisk, let pictures):
            noteReceivingSongs(false)
            unsettledFolderChange = []
            if pictures != folderPictures {
                scheduleFolderCovers(pictures)
            } else if hasReceived {
                await EnrichmentCoordinator.shared.resume()
            }
            if checkingVersions { scheduleRevisionPass(for: indexedOnDisk) }
        case .changed(let changes):
            noteReceivingSongs(!changes.arriving.isEmpty)
            let settled = changes.added.union(changes.removed)
            guard !settled.isEmpty, settled != unsettledFolderChange else { return }
            unsettledFolderChange = settled
            MidgarLog.info(
                "Library folder changed while running: \(settled.count) songs added or removed, \(changes.arriving.count) still arriving, rescanning",
                category: .content
            )
            await reload(leavingFreshFiles: !changes.arriving.isEmpty)
        }
    }

    @concurrent
    nonisolated private func compareFolderWithIndex() async -> FolderComparison {
        guard let listing = filesOnDisk() else { return .unread }
        let knownPaths: Set<String>
        do {
            knownPaths = try db.fetchAllTrackRelativePaths()
        } catch {
            MidgarLog.error("DB fetch paths error: \(error.localizedDescription)", category: .database)
            return .unread
        }
        let changes = listing.changes(since: knownPaths, isBeingWritten: wasWrittenJustNow)
        guard changes == LibraryFolderListing.Changes(added: [], removed: [], arriving: []) else { return .changed(changes) }
        return .inSync(
            indexedOnDisk: listing.songs.subtracting(ScanJournal.quarantinedPaths()), pictures: listing.pictures
        )
    }

    /// Whether the file changed within `settleInterval` of now, which a copy
    /// still in flight keeps doing and a finished one stops doing. A modified
    /// date far in the future, from a computer with its clock or zone wrong, is
    /// not a copy in flight and must not keep the song out of the library.
    nonisolated func wasWrittenJustNow(_ relativePath: String) -> Bool {
        let url = documentsDirectory.appendingPathComponent(relativePath, isDirectory: false)
        guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        else { return false }
        return abs(Date().timeIntervalSince(modified)) < Self.settleInterval
    }
}
