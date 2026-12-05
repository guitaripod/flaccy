#if os(iOS)
import FlaccyCore
import FlaccyEngine
import MidgarCore
import UIKit

/// Lands a widget tap where the widget pointed: the full player for the song, an album or playlist page for those
/// Jump Back In entries, and a mix or radio straight into playback with the player open, the way Home's own tiles
/// behave. A launch the tap started waits for the library and the saved queue first.
enum WidgetRouteOpener {

    static func open(_ route: WidgetRoute, tabs: AppTabBarController, player: PlayerContainerViewController) async {
        MidgarLog.info("Opened a widget link: \(route.logName)", category: .ui)
        switch route {
        case .nowPlaying:
            await IntentLibrary.restoreSavedQueue()
            guard AudioPlayer.shared.currentTrack != nil else { return }
            player.expand()
        case .context(let kind, let id):
            await openContext(kind: PlaybackContext.Kind(rawValue: kind), id: id, tabs: tabs, player: player)
        }
    }

    private static func openContext(
        kind: PlaybackContext.Kind?, id: String, tabs: AppTabBarController, player: PlayerContainerViewController
    ) async {
        switch kind {
        case .album:
            let albums = await IntentLibrary.albums()
            guard let album = albums.first(where: { HomeKeys.album(title: $0.title, credit: $0.artist) == id }) else {
                return MidgarLog.notice("Widget album is no longer in the library", category: .ui)
            }
            show(AlbumDetailViewController(album: album), tabs: tabs, player: player)
        case .playlist:
            guard let playlistID = Int64(id) else { return }
            let name = WidgetShelfStore.read().recents.first { $0.kind == PlaybackContext.Kind.playlist.rawValue && $0.contextID == id }?.title ?? ""
            show(PlaylistDetailViewController(playlistId: playlistID, playlistName: name), tabs: tabs, player: player)
        case .mix:
            await WidgetContextPlayback.play(mixID: id)
            player.expand()
        case .radio:
            await WidgetContextPlayback.startRadio(id: id)
            player.expand()
        case .queue, nil:
            break
        }
    }

    private static func show(_ page: UIViewController, tabs: AppTabBarController, player: PlayerContainerViewController) {
        player.collapseIfExpanded()
        tabs.show(.home)
        tabs.homeNavigation.popToRootViewController(animated: false)
        tabs.pushOnSelected(page)
    }
}
#endif
