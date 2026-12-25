import FlaccyCore
import MidgarCore
import UIKit

/// A screen with something on it Escape puts away before the window's own
/// states are reached: a search being edited, a playlist's Edit mode.
@MainActor
protocol EscapeDismissing: AnyObject {

    var canDismissWithEscape: Bool { get }

    func dismissWithEscape()
}

/// What the menu bar and keyboard shortcuts act on: the tabs, the player and
/// the root of the window in front. Each scene makes one and hands it the
/// stage when it becomes active.
final class AppCommandTarget {

    private(set) static weak var current: AppCommandTarget?

    private weak var window: UIWindow?
    private weak var tabs: AppTabBarController?
    private weak var player: PlayerContainerViewController?
    private weak var root: RootContainerViewController?

    init(window: UIWindow, tabs: AppTabBarController, player: PlayerContainerViewController, root: RootContainerViewController) {
        self.window = window
        self.tabs = tabs
        self.player = player
        self.root = root
    }

    func becomeCurrent() {
        Self.current = self
    }

    private var hasTrack: Bool { AudioPlayer.shared.currentTrack != nil }

    private var presenter: UIViewController? {
        TrialRunwayPresenter.topmostViewController(in: window)
    }

    /// Whether `action` means something right now; the menu dims it otherwise
    /// and its shortcut does nothing.
    func canPerform(_ action: Selector) -> Bool {
        switch action {
        case #selector(AppDelegate.flaccyTogglePlayPause(_:)), #selector(AppDelegate.flaccyNextTrack(_:)),
             #selector(AppDelegate.flaccyPreviousTrack(_:)), #selector(AppDelegate.flaccyToggleLove(_:)),
             #selector(AppDelegate.flaccySongLouder(_:)), #selector(AppDelegate.flaccySongQuieter(_:)):
            return hasTrack
        case #selector(AppDelegate.flaccyShowSongVolume(_:)), #selector(AppDelegate.flaccyToggleLyrics(_:)),
             #selector(AppDelegate.flaccyGetInfo(_:)), #selector(AppDelegate.flaccyEditArtwork(_:)),
             #selector(AppDelegate.flaccyToggleNowPlaying(_:)):
            return hasTrack && !isPresenting
        case #selector(AppDelegate.flaccyTogglePlayerColumn(_:)):
            return root?.canShowPlayerColumn == true && !isPresenting
        case #selector(AppDelegate.flaccyReturnToColumn(_:)):
            return canEscape
        case #selector(AppDelegate.flaccyFind(_:)), #selector(AppDelegate.flaccyShowHome(_:)),
             #selector(AppDelegate.flaccyShowDiscover(_:)),
             #selector(AppDelegate.flaccyShowRecap(_:)), #selector(AppDelegate.flaccyShowAlbums(_:)),
             #selector(AppDelegate.flaccyShowSongs(_:)), #selector(AppDelegate.flaccyShowArtists(_:)),
             #selector(AppDelegate.flaccyShowGenres(_:)),
             #selector(AppDelegate.flaccyShowPlaylists(_:)), #selector(AppDelegate.flaccyImportFiles(_:)),
             #selector(AppDelegate.flaccyShowSettings(_:)), #selector(AppDelegate.flaccyNewPlaylist(_:)),
             #selector(AppDelegate.flaccyImportPlaylist(_:)),
             #selector(AppDelegate.flaccyShowEqualizer(_:)), #selector(AppDelegate.flaccyToggleQueue(_:)):
            return !isPresenting
        default:
            return true
        }
    }

    /// True while a sheet or full-screen flow is up: commands that present
    /// something or move the window underneath wait until it is dismissed;
    /// playback keeps answering.
    private var isPresenting: Bool {
        window?.rootViewController?.presentedViewController != nil
    }

    /// The page in the selected tab's stack the person is looking at.
    private var visibleScreen: UIViewController? {
        guard let selected = tabs?.selectedViewController else { return nil }
        return (selected as? UINavigationController)?.topViewController ?? selected
    }

    /// The sheet Escape may close: the topmost one, unless it is one that must
    /// be answered or a system picker with its own cancel path.
    private var dismissibleSheet: UIViewController? {
        guard let presented = window?.rootViewController?.presentedViewController else { return nil }
        var top: UIViewController? = presented
        while let next = top?.presentedViewController { top = next }
        guard let top,
              !top.isModalInPresentation,
              !(top is UIAlertController),
              !(top is UIDocumentPickerViewController),
              !(top is UIActivityViewController) else { return nil }
        return top
    }

    /// True when Escape has something to put away.
    private var canEscape: Bool {
        if isPresenting { return dismissibleSheet != nil }
        if let screen = visibleScreen as? EscapeDismissing, screen.canDismissWithEscape { return true }
        if player?.isExpanded == true { return true }
        return root?.showsPlayerColumn == true && player?.isSpread == true
    }

    /// Whether `action` is a setting that is on now, shown as a checkmark.
    func isOn(_ action: Selector) -> Bool {
        let player = AudioPlayer.shared
        switch action {
        case #selector(AppDelegate.flaccyToggleShuffle(_:)): return player.shuffleEnabled
        case #selector(AppDelegate.flaccyCycleRepeat(_:)): return player.repeatMode != .off
        case #selector(AppDelegate.flaccyToggleLove(_:)):
            return player.currentTrack.map { LovedTracksService.shared.isLoved(track: $0) } ?? false
        case #selector(AppDelegate.flaccyTogglePlayerColumn(_:)):
            return root?.showsPlayerColumn == true
        default: return false
        }
    }

    func showSettings() {
        guard let tabs, let presenter else { return }
        presenter.present(SettingsViewController.makePresented(library: tabs.library), animated: true)
    }

    func importFiles() {
        guard let library = tabs?.library else { return }
        library.performWhenVisible { library.importTapped() }
    }

    func importPlaylist() {
        guard let tabs, let presenter else { return }
        tabs.library.importPlaylistTapped(presentingFrom: presenter)
    }

    func newPlaylist() {
        guard let tabs, let presenter else { return }
        tabs.library.createPlaylistTapped(presentingFrom: presenter)
    }

    func find() {
        player?.collapseIfExpanded()
        tabs?.show(.search)
        tabs?.search.focusSearchField()
    }

    func show(_ destination: AppTabBarController.Destination) {
        player?.collapseIfExpanded()
        UISelectionFeedbackGenerator().selectionChanged()
        tabs?.show(destination)
    }

    func showLibrary(_ segment: LibraryViewModel.Segment) {
        player?.collapseIfExpanded()
        UISelectionFeedbackGenerator().selectionChanged()
        tabs?.showLibrary(segment)
    }

    func toggleQueue() {
        player?.toggleCenterState(.queue)
    }

    func toggleLyrics() {
        player?.toggleCenterState(.lyrics)
    }

    func toggleNowPlaying() {
        player?.toggleFullPlayer()
    }

    /// Escape: closes what is on top of the page in the order the person sees
    /// it — a sheet, the full player, a spread Now Playing column — then ends
    /// a search or an edit on the page underneath.
    func escape() {
        if let sheet = dismissibleSheet {
            sheet.dismiss(animated: true)
            return
        }
        guard !isPresenting else { return }
        if root?.showsPlayerColumn == true, player?.isSpread == true {
            player?.collapseIfExpanded()
            return
        }
        if player?.isExpanded == true {
            player?.collapse()
            return
        }
        if let screen = visibleScreen as? EscapeDismissing, screen.canDismissWithEscape {
            screen.dismissWithEscape()
        }
    }

    /// Puts the Now Playing column away when it is on screen, and otherwise
    /// brings it out, a column waiting for its turn beside the sidebar included.
    func togglePlayerColumn() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if root?.showsPlayerColumn == true {
            PlayerColumnSetting.setShown(false)
        } else {
            root?.giveColumnTheTurn()
        }
    }

    func togglePlayPause() {
        if !PreviewPlayer.shared.obey(.toggle) { AudioPlayer.shared.togglePlayPause() }
    }

    func nextTrack() {
        if !PreviewPlayer.shared.obey(.next) { AudioPlayer.shared.nextTrack() }
    }

    func previousTrack() {
        if !PreviewPlayer.shared.obey(.previous) { AudioPlayer.shared.previousTrack() }
    }

    func toggleShuffle() {
        AudioPlayer.shared.toggleShuffle()
    }

    func cycleRepeat() {
        AudioPlayer.shared.cycleRepeatMode()
    }

    func toggleLove() {
        player?.toggleLoveForPlayingSong()
    }

    func showEqualizer() {
        guard let presenter else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        presenter.present(EqualizerViewController.makePresented(), animated: true)
    }

    func showSongInfo() {
        guard let track = AudioPlayer.shared.currentTrack, let presenter else { return }
        TrackInfoViewController.present(tracks: [track], from: presenter)
    }

    func editSongArtwork() {
        guard let track = AudioPlayer.shared.currentTrack, let presenter else { return }
        ArtworkEditorViewController.editAlbum(of: track, from: presenter)
    }

    func showSongVolume() {
        guard let track = AudioPlayer.shared.currentTrack, let presenter else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        presenter.present(SongVolumeViewController.makePresented(for: track), animated: true)
    }

    /// Moves the playing song's own level one step and says where it landed,
    /// as the Mac does for ⇧⌘↑ and ⇧⌘↓.
    func nudgeSongVolume(by steps: Int) {
        guard let track = AudioPlayer.shared.currentTrack, let view = presenter?.view else { return }
        let store = SongVolumeStore.shared
        do {
            let level = try store.set(SongGain.stepped(store.level(for: track), by: steps), for: track)
            UISelectionFeedbackGenerator().selectionChanged()
            ToastView.show(["\(SongVolumeCopy.title) \(SongVolumeCopy.level(level))", track.title].joinedByDots(), in: view)
        } catch {
            MidgarLog.error("Song volume nudge failed: \(error.localizedDescription)", category: .playback)
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            ToastView.show(SongVolumeCopy.saveFailed(title: track.title), in: view, style: .error)
        }
    }
}
