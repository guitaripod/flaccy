import AppKit
import FlaccyCore

/// The download entries of the song, album and playlist menus on the Mac, and the question before a big one.
@MainActor
enum MacRemoteDownloadActions {

    /// The menu item for these tracks: nil when none is from a server, Remove Download when every remote one is
    /// downloaded already, Stop Downloading while the rest are on their way, Download otherwise.
    static func menuItem(for tracks: [Track], window: NSWindow?) -> NSMenuItem? {
        guard let state = RemoteDownloads.menuState(for: tracks) else { return nil }
        let remote = tracks.compactMap { $0.remoteSong?.path }
        switch state {
        case .download:
            return ClosureMenuItem(title: RemoteCopy.downloadAction, systemImage: "arrow.down.circle") { [weak window] in
                download(paths: remote, in: window)
            }
        case .stopDownloading:
            return stopItem(paths: remote)
        case .removeDownload:
            return removeItem(paths: remote, window: window)
        }
    }

    /// The menu of a Download button whose songs are here or on their way.
    static func menu(for offer: RemoteDownloadOffer, paths: [String], window: NSWindow?) -> NSMenu {
        let menu = NSMenu()
        switch offer {
        case .nothing, .download:
            break
        case .downloaded:
            menu.addItem(removeItem(paths: paths, window: window))
        case .downloading, .waitingForConnection:
            menu.addItem(ClosureMenuItem(title: RemoteCopy.pauseDownloads, systemImage: "pause") {
                RemoteDownloadQueue.shared.pause()
            })
            menu.addItem(stopItem(paths: paths))
        case .paused:
            menu.addItem(resumeItem(title: RemoteCopy.resumeDownloads))
            menu.addItem(stopItem(paths: paths))
        case .stuck(let reason, _, _):
            menu.addItem(.sectionHeader(title: reason))
            menu.addItem(resumeItem(title: String(localized: "Try Again")))
            menu.addItem(stopItem(paths: paths))
        }
        return menu
    }

    /// Downloads what is missing of these songs, after a yes when that is a lot.
    static func download(paths: [String], in window: NSWindow?) {
        Task { @MainActor [weak window] in
            let (wanted, question) = await RemoteDownloadQuestion.about(paths)
            guard !wanted.isEmpty else { return }
            guard question.needsAnswer, let window else { return start(wanted, in: window) }
            let alert = NSAlert()
            alert.messageText = question.title
            alert.informativeText = question.message
            alert.addButton(withTitle: RemoteCopy.downloadAction)
            alert.addButton(withTitle: String(localized: "Cancel"))
            guard await alert.beginSheetModal(for: window) == .alertFirstButtonReturn else { return }
            start(wanted, in: window)
        }
    }

    private static func start(_ paths: [String], in window: NSWindow?) {
        Task { @MainActor [weak window] in
            if let refusal = await RemoteDownloads.request(paths: paths) {
                MacToast.show(refusal, style: .error, in: window)
            } else {
                MacToast.show(RemoteCopy.downloading(paths.count), style: .info, in: window)
            }
        }
    }

    private static func resumeItem(title: String) -> NSMenuItem {
        ClosureMenuItem(title: title, systemImage: "arrow.clockwise") { RemoteDownloadQueue.shared.resume() }
    }

    private static func stopItem(paths: [String]) -> NSMenuItem {
        ClosureMenuItem(title: RemoteCopy.stopDownloading, systemImage: "stop.circle") {
            RemoteDownloadQueue.shared.stop(paths)
        }
    }

    private static func removeItem(paths: [String], window: NSWindow?) -> NSMenuItem {
        ClosureMenuItem(title: RemoteCopy.removeDownloadAction, systemImage: "xmark.circle") { [weak window] in
            Task { @MainActor in
                let removed = await RemoteDownloads.remove(paths: paths)
                MacToast.show(RemoteCopy.downloadsRemoved(removed), style: .info, in: window)
            }
        }
    }
}
