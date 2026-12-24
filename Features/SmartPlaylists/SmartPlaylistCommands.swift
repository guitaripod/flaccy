import FlaccyCore
import FlaccyEngine
import MidgarCore
import UIKit

/// What the iPhone and iPad can do to a whole smart playlist, from its row in the library or its page: play it,
/// queue it, change its rules, keep its songs as an ordinary playlist or delete it. Every command works the songs out
/// fresh, so a list drawn before a play or a love never plays the wrong ones.
@MainActor
enum SmartPlaylistCommands {

    static func play(id: Int64, shuffled: Bool, in view: UIView?) {
        withSongs(id: id, in: view) { record, tracks in
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            AudioPlayer.shared.play(
                shuffled ? tracks.shuffled() : tracks, startingAt: 0,
                context: SmartPlaylistLibrary.context(id: id, name: record.name)
            )
        }
    }

    static func playNext(id: Int64, in view: UIView?) {
        withSongs(id: id, in: view) { _, tracks in
            for track in tracks.reversed() { AudioPlayer.shared.insertNext(track) }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            if let view { ToastView.show(String(localized: "Playing next"), in: view, style: .success) }
        }
    }

    static func addToQueue(id: Int64, in view: UIView?) {
        withSongs(id: id, in: view) { _, tracks in
            for track in tracks { AudioPlayer.shared.addToQueue(track) }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            if let view { ToastView.show(String(localized: "Added to queue"), in: view, style: .success) }
        }
    }

    /// Opens the editor on the playlist's rules.
    static func edit(id: Int64, from host: UIViewController) {
        guard let record = try? DatabaseManager.shared.fetchSmartPlaylist(id: id) else { return }
        SmartPlaylistEditorViewController.present(editing: record, from: host)
    }

    /// Keeps the songs the rules pick now as an ordinary playlist the person can reorder and edit.
    static func saveAsPlaylist(id: Int64, from host: UIViewController) {
        withSongs(id: id, in: host.view) { [weak host] record, tracks in
            guard let host else { return }
            PlaylistWriter.promptNew(with: tracks, from: host, suggestedName: record.name)
        }
    }

    static func confirmDelete(id: Int64, name: String, from host: UIViewController, sourceView: UIView? = nil, then: (() -> Void)? = nil) {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        let alert = UIAlertController(
            title: SmartPlaylistCopy.deleteTitle, message: SmartPlaylistCopy.deleteMessage(name), preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: PlaylistCopy.delete, style: .destructive) { [weak host] _ in
            do {
                try SmartPlaylistLibrary.delete(id: id)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                then?()
            } catch {
                MidgarLog.error("Smart playlist \(id) could not be deleted: \(error.localizedDescription)", category: .database)
                if let view = host?.view { ToastView.show(SmartPlaylistCopy.deleteFailed(name), in: view, style: .error) }
            }
        })
        host.present(alert, animated: true)
    }

    /// The playlist's whole menu: play and queue, then edit, keep and delete.
    static func menu(id: Int64, name: String, from host: UIViewController, deleted: (() -> Void)? = nil) -> UIMenu {
        let view = host.view
        let playback: [UIMenuElement] = [
            UIAction(title: String(localized: "Play"), image: UIImage(systemName: "play.fill")) { _ in
                play(id: id, shuffled: false, in: view)
            },
            UIAction(title: String(localized: "Shuffle"), image: UIImage(systemName: "shuffle")) { _ in
                play(id: id, shuffled: true, in: view)
            },
            UIAction(title: String(localized: "Play Next"), image: UIImage(systemName: "text.insert")) { _ in
                playNext(id: id, in: view)
            },
            UIAction(title: String(localized: "Add to Queue"), image: UIImage(systemName: "text.append")) { _ in
                addToQueue(id: id, in: view)
            },
        ]
        let manage: [UIMenuElement] = [
            UIAction(title: SmartPlaylistCopy.editRulesMenu, image: UIImage(systemName: "slider.horizontal.3")) { [weak host] _ in
                guard let host else { return }
                edit(id: id, from: host)
            },
            UIAction(title: SmartPlaylistCopy.saveAsPlaylist, image: UIImage(systemName: "square.and.arrow.down")) { [weak host] _ in
                guard let host else { return }
                saveAsPlaylist(id: id, from: host)
            },
        ]
        let delete = UIAction(
            title: SmartPlaylistCopy.deleteMenu, image: UIImage(systemName: "trash"), attributes: .destructive
        ) { [weak host] _ in
            guard let host else { return }
            confirmDelete(id: id, name: name, from: host, then: deleted)
        }
        return UIMenu(children: [
            UIMenu(options: .displayInline, children: playback),
            UIMenu(options: .displayInline, children: [downloadEntry(id: id, in: host)]),
            UIMenu(options: .displayInline, children: manage),
            UIMenu(options: .displayInline, children: [delete]),
        ])
    }

    /// The download entry, worked out when the menu opens since the rules decide the songs; nothing for songs that are
    /// all stored on this device.
    private static func downloadEntry(id: Int64, in host: UIViewController) -> UIMenuElement {
        UIDeferredMenuElement.uncached { [weak host] finish in
            Task { @MainActor in
                let tracks = await SmartPlaylistLibrary.load(id: id)?.tracks ?? []
                finish([host.flatMap { RemoteDownloadActions.action(for: tracks, in: $0) }].compactMap { $0 })
            }
        }
    }

    /// Runs `body` with the playlist's songs now, or says nothing matches.
    private static func withSongs(id: Int64, in view: UIView?, _ body: @escaping (SmartPlaylistRecord, [Track]) -> Void) {
        Task { @MainActor in
            guard let loaded = await SmartPlaylistLibrary.load(id: id) else { return }
            guard !loaded.tracks.isEmpty else {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                if let view { ToastView.show(SmartPlaylistCopy.nothingToPlay(loaded.record.name), in: view, style: .info) }
                return
            }
            body(loaded.record, loaded.tracks)
        }
    }
}
