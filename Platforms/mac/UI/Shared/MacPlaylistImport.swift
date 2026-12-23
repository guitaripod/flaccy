import AppKit
import FlaccyCore
import FlaccyEngine
import MidgarCore

/// Playlists other players exported, on the Mac: the open panel for them, and the page each becomes.
enum MacPlaylistImport {

    static func choose(in window: NSWindow?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = PlaylistImporter.contentTypes
        panel.prompt = String(localized: "Import")
        panel.beginSheetModal(for: window) { response in
            guard response == .OK else { return }
            run(panel.urls, in: window)
        }
    }

    static func run(_ urls: [URL], in window: NSWindow?) {
        Task {
            show(await PlaylistImporter.save(
                alone: urls, show: { MacToast.showLive(ImportOutcomeCopy.scanning, in: window) }, hide: { $0.dismiss() }
            ), in: window)
        }
    }

    /// Saves the playlists that came along with music, now that the music is in. When none of it is, the person has that to
    /// deal with first, and hears of a playlist only if it found its songs all the same. Songs that failed to come in stay
    /// on the toast that says so.
    static func finish(_ files: [PlaylistImporter.File], after music: LibraryImportOutcome, in window: NSWindow?) async {
        let report = await PlaylistImporter.save(files)
        let music = ImportOutcomeCopy.report(music)
        guard !music.isDeadEnd || !report.saved.isEmpty else { return }
        show(report, in: window, keepingToast: music.isFailure && !music.isDeadEnd)
    }

    /// Opens the playlist a file became, or the Playlists page for several, and says there what the person should know.
    private static func show(_ report: PlaylistImporter.Report, in window: NSWindow?, keepingToast: Bool = false) {
        guard report != PlaylistImporter.Report() else { return }
        NotificationCenter.default.post(name: .flaccyPlaylistsDidChange, object: nil)
        if report.saved.count > 1 {
            NotificationCenter.default.post(
                name: .flaccyShowSection, object: nil, userInfo: [SectionNotificationKey.section: SidebarSection.playlists.rawValue]
            )
        } else if let playlist = report.saved.first {
            LibraryNavigator.revealPlaylist(id: playlist.id)
        }
        if !keepingToast, let toast = PlaylistImportCopy.toast(report) {
            MacToast.show(toast.message, style: toast.kind.style, in: window)
        }
        PlaylistImportCopy.notices(report).forEach { show($0, in: window) }
    }

    /// A sheet that waits its turn when the window already has one.
    private static func show(_ notice: PlaylistImportCopy.Notice, in window: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = notice.title
        alert.informativeText = notice.message
        alert.addButton(withTitle: String(localized: "OK"))
        if !notice.songs.isEmpty { alert.addButton(withTitle: PlaylistImportCopy.copyList) }
        let respond: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertSecondButtonReturn else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(notice.songs.joined(separator: "\n"), forType: .string)
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        if let window {
            alert.beginSheetModal(for: window, completionHandler: respond)
        } else {
            respond(alert.runModal())
        }
    }
}

extension PlaylistImportCopy.Toast.Kind {

    fileprivate var style: MacToast.Style {
        switch self {
        case .added: .success
        case .nothingNew: .info
        case .failed: .error
        }
    }
}
