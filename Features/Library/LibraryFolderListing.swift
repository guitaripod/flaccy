import FlaccyCore
import Foundation

/// What a walk of the library folder finds: every song by its path under it, the names of the pictures lying in each of its
/// folders, which `FolderCovers` picks covers from, and the folders it could not look into.
nonisolated struct LibraryFolderListing: Sendable {

    private(set) var songs: Set<String> = []
    private(set) var pictures: [String: [String]] = [:]
    private(set) var unread = UnreadFolders()

    /// Walks `root`, or answers nil when that cannot be begun. Folders a system keeps for itself are passed by. A song whose
    /// path is in `leaving` already plays from a server and is on its way out, so it is not one of the folder's any more.
    /// `found` hears the running count of songs.
    init?(
        of root: URL, leaving: Set<String>, relativePath: (URL) -> String, found: (Int) -> Void
    ) {
        var closed: [(URL, any Error)] = []
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles],
            errorHandler: { folder, error in
                closed.append((folder, error))
                return true
            }
        ) else { return nil }
        while let file = enumerator.nextObject() as? URL {
            guard Library.audioExtensions.contains(file.pathExtension.lowercased()) else {
                if SystemFolders.contains(file.lastPathComponent) { enumerator.skipDescendants() }
                guard ArtworkLocalRules.isCandidate(fileName: file.lastPathComponent) else { continue }
                pictures[relativePath(file.deletingLastPathComponent()), default: []].append(file.lastPathComponent)
                continue
            }
            let path = relativePath(file)
            guard !leaving.contains(path) else { continue }
            songs.insert(path)
            found(songs.count)
        }
        for (folder, error) in closed { unread.note(relativePath(folder), cause: Self.cause(of: error)) }
    }

    /// How the folder differs from the index.
    struct Changes: Equatable, Sendable {
        var added: Set<String> = []
        var removed: Set<String> = []
        /// The songs that are new and still being written, which a later look finds complete.
        var arriving: Set<String> = []
    }

    /// Which differences are worth a reload: each of them once, since what one reload could not settle the next would not
    /// either. A song that is gone and a song of the same name that is back are two differences.
    struct ReloadedChanges {
        private var last = Changes()

        mutating func isNew(_ changes: Changes) -> Bool {
            let settled = Changes(added: changes.added, removed: changes.removed)
            guard settled != Changes(), settled != last else { return false }
            last = settled
            return true
        }

        mutating func folderIsInSync() {
            last = Changes()
        }
    }

    func changes(since known: Set<String>, isBeingWritten: (String) -> Bool) -> Changes {
        let new = songs.subtracting(known)
        let arriving = new.filter(isBeingWritten)
        return Changes(added: new.subtracting(arriving), removed: missing(from: known), arriving: arriving)
    }

    /// The songs of the index that have left the folder. One in a folder that could not be read may still be there, so it is
    /// not among them.
    func missing(from known: Set<String>) -> Set<String> {
        let absent = known.subtracting(songs)
        return unread.isEmpty ? absent : absent.filter { !unread.hold($0) }
    }

    /// The system's own words for why a folder could not be read, without the sentence Foundation makes of them.
    private static func cause(of error: any Error) -> String {
        guard let system = (error as NSError).underlyingErrors.first as? NSError, system.domain == NSPOSIXErrorDomain else {
            return error.localizedDescription
        }
        return String(cString: strerror(Int32(system.code)))
    }
}
