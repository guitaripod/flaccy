#if !LEGACY_MAC_HANDOFF
import AppKit
import FlaccyCore
import MidgarCore

/// Lands a widget click where the widget pointed on the Mac: the window for the song, the album or playlist in the
/// library for those Jump Back In entries, and a mix or radio straight into playback, as Home's own tiles do.
enum MacWidgetRouteOpener {

    static func open(_ route: WidgetRoute, window: NSWindowController?) async {
        MidgarLog.info("Opened a widget link: \(route.logName)", category: .ui)
        window?.showWindow(nil)
        NSApp.activate()
        guard case .context(let kind, let id) = route else {
            return await IntentLibrary.restoreSavedQueue()
        }
        switch PlaybackContext.Kind(rawValue: kind) {
        case .album:
            let albums = await IntentLibrary.albums()
            guard let album = albums.first(where: { HomeKeys.album(title: $0.title, credit: $0.artist) == id }) else {
                return MidgarLog.notice("Widget album is no longer in the library", category: .ui)
            }
            LibraryNavigator.revealAlbum(title: album.title, artist: album.artist)
        case .playlist:
            if let playlistID = Int64(id) { LibraryNavigator.revealPlaylist(id: playlistID) }
        case .mix:
            await WidgetContextPlayback.play(mixID: id)
        case .radio:
            await WidgetContextPlayback.startRadio(id: id)
        case .queue, nil:
            break
        }
    }
}
#endif
