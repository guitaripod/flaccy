import FlaccyCore
import Foundation
import MidgarCore

/// Which files leave when every song stored on this device is removed, decided from a listing of the library folder alone.
///
/// A folder the app owns (the iPhone and iPad's Documents, the Mac's own music folder) gives up every top-level item but the
/// reserved ones, such as the person's themes. A folder the person chose on the Mac gives up only music: a top-level folder
/// whose files are all songs and what rides along with an album (lyrics, art, cue sheets, rip logs, booklets) goes whole,
/// and from a folder that also holds anything else only the songs and their lyrics leave. A folder without a song stays.
nonisolated enum LocalMusicSweep {

    /// One top-level item of the library folder: a file, or a folder with the paths of the files inside it.
    struct Entry: Equatable, Sendable {
        let name: String
        let files: [String]?

        static func file(_ name: String) -> Entry { Entry(name: name, files: nil) }
        static func folder(_ name: String, _ files: [String]) -> Entry { Entry(name: name, files: files) }
    }

    static let reservedNames: Set<String> = ["Themes"]

    static let companionExtensions: Set<String> = [
        "lrc", "txt", "cue", "log", "m3u", "m3u8", "nfo", "sfv", "md5", "accurip", "ffp", "pdf",
        "jpg", "jpeg", "png", "gif", "webp", "bmp", "tif", "tiff", "heic", "flaccy-part",
    ]

    /// The paths under the library folder to remove, each a whole item: top-level items first, in name order, then single files.
    static func plan(_ entries: [Entry], ownsFolder: Bool, audioExtensions: Set<String>) -> [String] {
        let sorted = entries.sorted { $0.name < $1.name }
        if ownsFolder {
            return sorted.filter { !reservedNames.contains($0.name) }.map(\.name)
        }
        var whole: [String] = []
        var singles: [String] = []
        let topLevelSongs = Set(sorted.compactMap { entry in
            entry.files == nil && isSong(entry.name, audioExtensions) ? stem(entry.name) : nil
        })
        for entry in sorted {
            guard let files = entry.files else {
                if isSong(entry.name, audioExtensions) || isLyrics(entry.name, of: topLevelSongs) { singles.append(entry.name) }
                continue
            }
            let songs = files.filter { isSong($0, audioExtensions) }
            guard !songs.isEmpty else { continue }
            if files.allSatisfy({ isSong($0, audioExtensions) || isCompanion($0) || isFinderClutter($0) }) {
                whole.append(entry.name)
                continue
            }
            let stems = Set(songs.map(stem))
            singles += files.filter { isSong($0, audioExtensions) || isLyrics($0, of: stems) }.sorted().map { entry.name + "/" + $0 }
        }
        return whole + singles
    }

    private static func isSong(_ path: String, _ audioExtensions: Set<String>) -> Bool {
        audioExtensions.contains(fileExtension(path))
    }

    private static func isCompanion(_ path: String) -> Bool {
        companionExtensions.contains(fileExtension(path))
    }

    private static func isFinderClutter(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        return name == ".DS_Store" || name.hasPrefix("._")
    }

    private static func isLyrics(_ path: String, of songStems: Set<String>) -> Bool {
        fileExtension(path) == "lrc" && songStems.contains(stem(path))
    }

    private static func fileExtension(_ path: String) -> String {
        (path as NSString).pathExtension.lowercased()
    }

    private static func stem(_ path: String) -> String {
        (path as NSString).deletingPathExtension
    }
}

/// What taking the files away did.
nonisolated struct LocalMusicFileOutcome: Equatable, Sendable {
    var removed = 0
    var failed = 0
    var firstFailure: String?
}

/// Takes the files of the songs stored on this device away. Files in a folder the app owns are renamed into a holding folder
/// on the same volume, one rename per top-level item however many songs it holds, so the library folder is empty at once and
/// the space comes back while the holding folder is deleted in the background, or at the next launch when the app stopped
/// first. Files in a folder the person chose go to the Trash. A marker kept from before the first file moves until the
/// database has let go of the songs makes a removal that a crash cut short finish at the next library load.
nonisolated enum LocalMusicRemovalFiles {

    private static let pendingKey = "flaccy.localMusicRemoval.pending"

    static var holdingRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Removing Music", isDirectory: true)
    }

    static var isPending: Bool {
        UserDefaults.standard.bool(forKey: pendingKey)
    }

    static func markPending() {
        UserDefaults.standard.set(true, forKey: pendingKey)
    }

    static func clearPending() {
        UserDefaults.standard.removeObject(forKey: pendingKey)
    }

    /// The top-level items of `root`, with the files inside each folder when `walkingFolders`, hidden files included so a
    /// folder that holds only a half-copied song still counts. A folder the app owns needs only the names.
    static func entries(of root: URL, walkingFolders: Bool) -> [LocalMusicSweep.Entry] {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: root.path) else { return [] }
        return names.compactMap { name in
            let url = root.appendingPathComponent(name)
            var isFolder: ObjCBool = false
            guard manager.fileExists(atPath: url.path, isDirectory: &isFolder) else { return nil }
            guard isFolder.boolValue else { return .file(name) }
            return .folder(name, walkingFolders ? files(under: url) : [])
        }
    }

    private static func files(under folder: URL) -> [String] {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return []
        }
        let base = folder.standardizedFileURL.path + "/"
        var files: [String] = []
        for case let url as URL in walker {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let path = url.standardizedFileURL.path
            files.append(path.hasPrefix(base) ? String(path.dropFirst(base.count)) : url.lastPathComponent)
        }
        return files
    }

    /// Every audio file under `root` by stored path, for work that needs the folder as it is now without a scan.
    static func audioPaths(under root: URL) -> Set<String> {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return []
        }
        var paths = Set<String>()
        for case let url as URL in walker where Library.audioExtensions.contains(url.pathExtension.lowercased()) {
            paths.insert(LibraryPaths.relativePath(of: url))
        }
        return paths
    }

    /// The room the items at `paths` under `root` take on the disk.
    static func bytes(of paths: [String], under root: URL) -> Int64 {
        paths.reduce(Int64(0)) { $0 + allocatedSize(of: root.appendingPathComponent($1)) }
    }

    static func allocatedSize(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        func size(_ item: URL) -> Int64 {
            guard let values = try? item.resourceValues(forKeys: keys), values.isRegularFile == true else { return 0 }
            return Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
        }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { return 0 }
        guard isFolder.boolValue else { return size(url) }
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var total: Int64 = 0
        for case let item as URL in walker { total += size(item) }
        return total
    }

    /// Renames each item into a fresh holding folder, deleting in place one that cannot be renamed. Returns the holding folder.
    static func stash(
        _ paths: [String], under root: URL, extra: [URL] = [], progress: (Int) -> Void = { _ in }
    ) -> (outcome: LocalMusicFileOutcome, holding: URL) {
        let manager = FileManager.default
        let holding = holdingRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        var outcome = LocalMusicFileOutcome()
        do {
            try manager.createDirectory(at: holding, withIntermediateDirectories: true)
        } catch {
            MidgarLog.error("Could not make the holding folder for removed music: \(error.localizedDescription)", category: .content)
        }
        let items = paths.map { root.appendingPathComponent($0) } + extra.filter { manager.fileExists(atPath: $0.path) }
        for (index, item) in items.enumerated() {
            let parked = holding.appendingPathComponent("\(index)", isDirectory: false)
            do {
                try manager.moveItem(at: item, to: parked)
                outcome.removed += 1
            } catch {
                do {
                    try manager.removeItem(at: item)
                    outcome.removed += 1
                } catch {
                    outcome.failed += 1
                    outcome.firstFailure = outcome.firstFailure ?? error.localizedDescription
                    MidgarLog.error("Could not remove \(item.lastPathComponent): \(error.localizedDescription)", category: .content)
                }
            }
            progress(index + 1)
        }
        return (outcome, holding)
    }

    /// Moves each item to the Trash, then removes the folders a single song left empty.
    static func trash(_ paths: [String], under root: URL, progress: (Int) -> Void = { _ in }) -> LocalMusicFileOutcome {
        var outcome = LocalMusicFileOutcome()
        var folders = Set<URL>()
        for (index, path) in paths.enumerated() {
            let item = root.appendingPathComponent(path)
            do {
                try FileManager.default.trashItem(at: item, resultingItemURL: nil)
                outcome.removed += 1
                if path.contains("/") { folders.insert(item.deletingLastPathComponent()) }
            } catch {
                outcome.failed += 1
                outcome.firstFailure = outcome.firstFailure ?? error.localizedDescription
                MidgarLog.error("Could not move \(path) to the Trash: \(error.localizedDescription)", category: .content)
            }
            progress(index + 1)
        }
        pruneEmptyFolders(folders, under: root)
        return outcome
    }

    private static let purgeLock = NSLock()

    /// Deletes every holding folder, the one a removal just filled and any a stopped app left behind, one pass at a time.
    static func purgeHolding() {
        purgeLock.lock()
        defer { purgeLock.unlock() }
        let manager = FileManager.default
        let root = holdingRoot
        guard let leftovers = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil), !leftovers.isEmpty else {
            return
        }
        for item in leftovers {
            do {
                try manager.removeItem(at: item)
            } catch {
                MidgarLog.error("Could not delete removed music still held: \(error.localizedDescription)", category: .content)
            }
        }
        MidgarLog.info("Deleted \(leftovers.count) holding folder(s) of removed music", category: .content)
    }

    private static func pruneEmptyFolders(_ folders: Set<URL>, under root: URL) {
        let rootPath = root.standardizedFileURL.path
        for folder in folders.sorted(by: { $0.path.count > $1.path.count }) {
            var current = folder.standardizedFileURL
            while current.path.hasPrefix(rootPath + "/"), isEmptyFolder(current) {
                try? FileManager.default.removeItem(at: current)
                current = current.deletingLastPathComponent()
            }
        }
    }

    private static func isEmptyFolder(_ folder: URL) -> Bool {
        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return false }
        return contents.allSatisfy { $0 == ".DS_Store" }
    }
}
