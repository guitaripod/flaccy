import AppKit
import FlaccyCore
import Foundation
import MidgarCore

/// Resolves the folder the mac library indexes in place. Defaults to a
/// container-private `Data/Music` folder that needs no permission prompt;
/// a user-chosen folder persists as an app-scoped security bookmark whose
/// access stays open for the app's lifetime so scans and playback URLs
/// resolve at any time. When the bookmarked folder is unreachable (external
/// drive unmounted) the root falls back to the default folder in an explicit
/// offline state so callers can suspend destructive work until it returns.
/// A network drive whose computer is away holds whoever asks for it for
/// minutes, so the folder is looked for on another thread (`BookmarkedFolder`)
/// and nobody waits for it longer than `patience`.
nonisolated final class LibraryRoot: @unchecked Sendable {

    static let shared = LibraryRoot()
    static let didChange = Notification.Name("LibraryRootDidChange")
    /// In `didChange`, the stand-in the library's songs were looked for in until its own folder came back; absent when another
    /// folder took its place.
    static let standInKey = "standIn"

    static let bookmarkKey = "flaccy.mac.libraryBookmark"
    static let defaultFolderName = "Music"

    /// How many seconds the first to ask gives a drive that has to wake up.
    private static let patience: TimeInterval = 3

    private let lock = NSLock()
    private var resolvedURL: URL?
    private var folder: BookmarkedFolder?
    private var fallbackActive = false
    private var isLooking = false
    /// Whether a drive was mounted while the folder was being looked for, perhaps too late for that look.
    private var looksAgain = false
    private var mountObserver: NSObjectProtocol?

    static var current: URL { shared.url }

    /// True when a persisted bookmark exists but did not resolve to a
    /// reachable folder, so the returned root is a stand-in and the real
    /// library is temporarily offline.
    var isFallbackActive: Bool {
        _ = url
        lock.lock()
        defer { lock.unlock() }
        return fallbackActive
    }

    /// Whether the offline folder is being looked for right now.
    var isLookingForFolder: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isLooking
    }

    /// Looks for an offline folder again in the background (called on volume
    /// mounts and app activation); posts `didChange` only when it is back.
    func retryFallbackResolutionIfNeeded() {
        lock.lock()
        defer { lock.unlock() }
        guard fallbackActive, let bookmark = Self.bookmark else { return }
        guard !isLooking else {
            looksAgain = true
            return
        }
        beginLookLocked(for: bookmark, reach: .connecting)
    }

    private static var bookmark: Data? {
        UserDefaults.standard.data(forKey: bookmarkKey)
    }

    private func beginLookLocked(for bookmark: Data, reach: BookmarkedFolder.Reach) {
        isLooking = true
        Task.detached { [self] in
            lookDidEnd(await DiskWork.run { BookmarkedFolder(bookmark, reach: reach) }, for: bookmark)
        }
    }

    /// Settles a look on the main thread, where nothing can ask for the folder between its return and the word about it.
    private func lookDidEnd(_ found: BookmarkedFolder?, for bookmark: Data) {
        DispatchQueue.main.async { [self] in
            guard let standIn = settleLook(found, for: bookmark) else { return }
            MidgarLog.info("Library root reconnected at \(url.path)", category: .content)
            NotificationCenter.default.post(name: Self.didChange, object: nil, userInfo: [Self.standInKey: standIn])
        }
    }

    /// Takes the folder a look found in place of the stand-in, which it answers, unless another folder was chosen meanwhile.
    private func settleLook(_ found: BookmarkedFolder?, for bookmark: Data) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        isLooking = false
        let isAnotherWanted = looksAgain
        looksAgain = false
        guard fallbackActive, let wanted = Self.bookmark else {
            found?.release()
            return nil
        }
        guard let found, wanted == bookmark else {
            found?.release()
            if isAnotherWanted || wanted != bookmark { beginLookLocked(for: wanted, reach: .onlyConnected) }
            return nil
        }
        let standIn = resolvedURL
        adoptLocked(found)
        return standIn
    }

    private func adoptLocked(_ found: BookmarkedFolder) {
        folder?.release()
        folder = found
        resolvedURL = found.url
        fallbackActive = false
        guard let refreshed = found.refreshedBookmark else { return }
        UserDefaults.standard.set(refreshed, forKey: Self.bookmarkKey)
        MidgarLog.info("Refreshed stale library bookmark", category: .content)
    }

    var url: URL {
        lock.lock()
        defer { lock.unlock() }
        if let resolvedURL { return resolvedURL }
        let resolved = resolveLocked()
        resolvedURL = resolved
        return resolved
    }

    var isUsingDefaultRoot: Bool {
        url.standardizedFileURL == Self.defaultRoot.standardizedFileURL
    }

    /// Whether the library's own folder, not its stand-in, lies on `volume`.
    func isOn(_ volume: URL) -> Bool {
        let folder = url.path
        let mountPoint = volume.standardizedFileURL.path
        return !isFallbackActive && (folder == mountPoint || folder.hasPrefix(mountPoint + "/"))
    }

    /// Whether the library's own folder lies on another computer's drive. Asks the file system, which may take its time.
    var isOnNetworkDrive: Bool {
        !isFallbackActive && (try? url.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal == false
    }

    /// The path of the folder the person chose, nil while the library lives in the container's own folder or the
    /// chosen folder is offline.
    var chosenFolderPath: String? {
        guard !isFallbackActive, !isUsingDefaultRoot else { return nil }
        return url.path
    }

    /// Where the chosen folder was when it was last seen, while it is offline.
    var offlineFolderPath: String? {
        guard isFallbackActive, let bookmark = Self.bookmark else { return nil }
        return URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: bookmark)?.path
    }

    func chooseFolder(_ folder: URL) throws {
        let bookmark = try folder.bookmarkData(
            options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil
        )
        let isTheMovedLibrary = HandoffFolderPrompt.pendingPath.map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL }
            == folder.standardizedFileURL
        UserDefaults.standard.set(bookmark, forKey: Self.bookmarkKey)
        HandoffFolderPrompt.clear()
        MidgarLog.info("Library root changed to \(folder.path)", category: .content)
        invalidateAndNotify(standIn: isTheMovedLibrary ? url : nil)
    }

    func resetToDefault() {
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        HandoffFolderPrompt.clear()
        MidgarLog.info("Library root reset to default container folder", category: .content)
        invalidateAndNotify()
    }

    private func invalidateAndNotify(standIn: URL? = nil) {
        lock.lock()
        folder?.release()
        folder = nil
        resolvedURL = nil
        lock.unlock()
        _ = url
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: Self.didChange, object: nil, userInfo: standIn.map { [Self.standInKey: $0] }
            )
        }
    }

    /// A folder that is not on a connected drive is found missing at once, and connecting a network drive for it goes on in the
    /// background. One that takes longer than `patience` counts as missing until it is found.
    private func resolveLocked() -> URL {
        guard let bookmark = Self.bookmark else {
            fallbackActive = HandoffFolderPrompt.isPending
            return Self.ensuredDefaultRoot()
        }
        let look = DiskWork.run(waitingAtMost: Self.patience) {
            BookmarkedFolder(bookmark, reach: .onlyConnected)
        } late: { [self] found in
            lookDidEnd(found, for: bookmark)
        }
        if let found = look ?? nil {
            adoptLocked(found)
            return found.url
        }
        fallbackActive = true
        observeMountsLocked()
        MidgarLog.notice("The library folder is offline, falling back to the default root", category: .content)
        if look == nil {
            isLooking = true
        } else if !isLooking {
            beginLookLocked(for: bookmark, reach: .askingToLogIn)
        }
        return Self.ensuredDefaultRoot()
    }

    private func observeMountsLocked() {
        guard mountObserver == nil else { return }
        mountObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didMountNotification, object: nil, queue: nil
        ) { [weak self] _ in
            self?.retryFallbackResolutionIfNeeded()
        }
    }

    /// The container's `Data/Music` cannot serve as the default root — macOS
    /// scaffolds it as a symlink to the user's real Music folder, which the
    /// sandbox denies. Application Support is genuinely container-private.
    private static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("flaccy", isDirectory: true)
            .appendingPathComponent(defaultFolderName, isDirectory: true)
            .standardizedFileURL
    }

    private static func ensuredDefaultRoot() -> URL {
        let root = defaultRoot
        if !FileManager.default.fileExists(atPath: root.path) {
            do {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            } catch {
                MidgarLog.error("Failed to create default library root: \(error.localizedDescription)", category: .content)
            }
        }
        return root
    }
}
