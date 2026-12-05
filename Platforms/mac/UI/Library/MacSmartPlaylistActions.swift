import AppKit
import FlaccyCore
import FlaccyEngine
import MidgarCore

/// What the Mac can do to a whole smart playlist, from its row in Playlists or its page: play it, queue it, change its
/// rules, keep its songs as an ordinary playlist or delete it. Every command works the songs out fresh.
@MainActor
enum MacSmartPlaylistActions {

    static func play(id: Int64, shuffled: Bool, in window: NSWindow?) {
        withSongs(id: id, in: window) { record, tracks in
            AudioPlayer.shared.play(
                shuffled ? tracks.shuffled() : tracks, startingAt: 0,
                context: SmartPlaylistLibrary.context(id: id, name: record.name)
            )
        }
    }

    /// The menu items for a smart playlist's row and its page's More button. `open` is left out on the page itself.
    static func menuItems(id: Int64, name: String, window: NSWindow?, open: (@MainActor @Sendable () -> Void)? = nil) -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        if let open {
            items.append(ClosureMenuItem(title: String(localized: "Open"), systemImage: "music.note.list", handler: open))
            items.append(.separator())
        }
        items.append(ClosureMenuItem(title: String(localized: "Play"), systemImage: "play.fill") {
            play(id: id, shuffled: false, in: window)
        })
        items.append(ClosureMenuItem(title: String(localized: "Shuffle"), systemImage: "shuffle") {
            play(id: id, shuffled: true, in: window)
        })
        items.append(ClosureMenuItem(title: String(localized: "Play Next"), systemImage: "text.line.first.and.arrowtriangle.forward") {
            withSongs(id: id, in: window) { _, tracks in
                for track in tracks.reversed() { AudioPlayer.shared.insertNext(track) }
                MacToast.show(String(localized: "Playing next"), style: .success, in: window)
            }
        })
        items.append(ClosureMenuItem(title: String(localized: "Add to Queue"), systemImage: "text.append") {
            withSongs(id: id, in: window) { _, tracks in
                for track in tracks { AudioPlayer.shared.addToQueue(track) }
                MacToast.show(String(localized: "Added to queue"), style: .success, in: window)
            }
        })
        items.append(.separator())
        items.append(ClosureMenuItem(title: SmartPlaylistCopy.editRulesMenu, systemImage: "slider.horizontal.3") {
            edit(id: id, in: window)
        })
        items.append(ClosureMenuItem(title: SmartPlaylistCopy.saveAsPlaylist, systemImage: "square.and.arrow.down") {
            withSongs(id: id, in: window) { record, tracks in
                PlaylistActions.promptForNewPlaylist(adding: tracks, suggestedName: record.name, in: window)
            }
        })
        items.append(ClosureMenuItem(title: SmartPlaylistCopy.deleteMenu, systemImage: "trash") {
            confirmDelete(id: id, name: name, in: window)
        })
        return items
    }

    static func edit(id: Int64, in window: NSWindow?) {
        guard let record = try? DatabaseManager.shared.fetchSmartPlaylist(id: id) else { return }
        MacSmartPlaylistEditor.present(editing: record, in: window)
    }

    static func confirmDelete(id: Int64, name: String, in window: NSWindow?) {
        guard let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = SmartPlaylistCopy.deleteTitle
        alert.informativeText = SmartPlaylistCopy.deleteMessage(name)
        alert.addButton(withTitle: PlaylistCopy.delete)
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            do {
                try SmartPlaylistLibrary.delete(id: id)
            } catch {
                MidgarLog.error("Smart playlist \(id) could not be deleted: \(error.localizedDescription)", category: .database)
                MacToast.show(SmartPlaylistCopy.deleteFailed(name), style: .error, in: window)
            }
        }
    }

    /// Runs `body` with the playlist's songs now, or says nothing matches.
    private static func withSongs(id: Int64, in window: NSWindow?, _ body: @escaping (SmartPlaylistRecord, [Track]) -> Void) {
        Task { @MainActor in
            guard let loaded = await SmartPlaylistLibrary.load(id: id) else { return }
            guard !loaded.tracks.isEmpty else {
                MacToast.show(SmartPlaylistCopy.nothingToPlay(loaded.record.name), style: .info, in: window)
                return
            }
            body(loaded.record, loaded.tracks)
        }
    }
}
