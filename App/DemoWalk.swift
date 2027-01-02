import MidgarCore
#if DEBUG && os(iOS) && targetEnvironment(simulator)
import FlaccyCore
import FlaccyEngine
import UIKit

/// Shows one screen after another in a single launch, so that `scripts/layout-walk.sh` can look at every text of every
/// screen in each language within a few minutes. Between two screens `tools/layout/layout_check.m` changes what
/// `FLACCY_ROUTE` says and calls `showRequestedScreen()` by its mangled name.
@MainActor
enum DemoWalk {

    private static weak var window: UIWindow?
    private static weak var tabs: AppTabBarController?
    fileprivate static weak var player: PlayerContainerViewController?
    /// How long the player takes to go down before the next screen may ask for it again.
    private static let playerGoesDown: TimeInterval = 0.9

    static func prepare(window: UIWindow, tabs: AppTabBarController, player: PlayerContainerViewController) {
        self.window = window
        self.tabs = tabs
        self.player = player
    }

    /// Takes away what the last screen left behind and shows the one `FLACCY_ROUTE` names by now.
    static func showRequestedScreen() {
        guard let window, let tabs, let player, let route = DemoMode.environment["FLACCY_ROUTE"], !route.isEmpty else { return }
        window.rootViewController?.dismiss(animated: false)
        tabs.dismiss(animated: false)
        for case let navigation as UINavigationController in tabs.viewControllers ?? [] {
            navigation.popToRootViewController(animated: false)
        }
        tabs.libraryNavigation.popToRootViewController(animated: false)
        let playerWasOpen = player.isExpanded
        player.collapseIfExpanded()
        DispatchQueue.main.asyncAfter(deadline: .now() + (playerWasOpen ? playerGoesDown : 0)) {
            DemoRouter.perform(route, window: window, tabs: tabs, player: player)
        }
    }
}

/// The screens a capture for the store never needed, which a walk through the whole app does.
extension DemoRouter {

    /// What comes before the name of a page of Settings in a route, as in `settings-library`.
    private static let settingsPrefix = "settings-"

    static func performFurther(_ route: String, tabs: AppTabBarController) {
        if route.hasPrefix(settingsPrefix) {
            presentSettings(on: String(route.dropFirst(settingsPrefix.count)), from: tabs)
            return
        }
        let albums = Library.shared.albums.filter { $0.tracks.count > 1 }
        switch route {
        case "welcome":
            let navigation = UINavigationController(rootViewController: WelcomeViewController())
            navigation.modalPresentationStyle = .fullScreen
            tabs.present(navigation, animated: false)
        case "showcase", "showcase-everything":
            let showcase = ShowcaseViewController()
            let navigation = UINavigationController(rootViewController: showcase)
            tabs.present(navigation, animated: false)
            if route == "showcase-everything" { showcase.showEverything(animated: false) }
        case "add-server": AddServerViewController.present(from: tabs, servers: RemoteServersViewModel())
        case "add-flaccy-server": AddFlaccyServerViewController.present(from: tabs)
        case "merge-summary": ServerMergeSummaryViewController.present(ServerPose.merged, from: tabs)
        case "server-detail":
            let page = FlaccyServerDetailViewController(record: ServerPose.record)
            tabs.present(UINavigationController(rootViewController: page), animated: false)
        case "server-move", "server-moving", "server-moved":
            ServerPose.move = switch route {
            case "server-moving": .moving(done: 412, total: ServerPose.offer.songs)
            case "server-moved": .finished(ServerPose.moved)
            default: .offer(ServerPose.offer)
            }
            ServerMoveViewController.present(serverID: ServerPose.id, from: tabs)
        case "watch-help", "watch-help-pair":
            let help = WatchSyncHelpViewController(topic: route == "watch-help" ? .install : .pair)
            help.modalPresentationStyle = .pageSheet
            tabs.present(help, animated: false)
        case "duplicates":
            guard let tracks = albums.first?.tracks else { return }
            DuplicateCopiesViewController.present(shown: tracks[0], others: [tracks[1]], from: tabs)
        case "artwork-editor":
            guard let album = albums.first else { return }
            let editor = ArtworkEditorViewController.present(for: ArtworkSubject(album: album), from: tabs)
            if let words = DemoMode.environment["FLACCY_COVER_SEARCH"] { editor.debugSearchOnline(words) }
        case "add-songs":
            guard let playlist = ((try? DatabaseManager.shared.fetchAllPlaylists()) ?? []).first, let id = playlist.id else { return }
            let picker = PlaylistAddSongsViewController(playlistId: id, playlistName: playlist.name)
            tabs.present(UINavigationController(rootViewController: picker), animated: false)
        case "lyrics-untimed":
            guard let album = albums.first(where: { $0.title == ScreenshotSeeder.heroAlbum }),
                  let index = album.tracks.firstIndex(where: { $0.title == ScreenshotSeeder.untimedTrack })
            else { return }
            AudioPlayer.shared.play(album.tracks, startingAt: index)
            DemoWalk.player?.expandShowingLyrics()
        case "lyrics-sheet":
            guard let track = albums.lazy.flatMap(\.tracks).first(where: { $0.title == ScreenshotSeeder.heroTrack }) else { return }
            TrackContextMenu.presentLyrics(for: track, in: tabs)
        case "song-volumes": presentSettings(pushing: SongVolumesViewController(), from: tabs)
        case "hidden-songs":
            let paths = albums.suffix(2).compactMap(\.tracks.last).map { LibraryPaths.relativePath(of: $0.fileURL) }
            if HiddenSongs.all().isEmpty { _ = try? DatabaseManager.shared.hideSongs(fileURLs: paths) }
            presentSettings(pushing: HiddenSongsViewController(), from: tabs)
        case "home-today":
            tabs.show(.home)
            Task { await tabs.home.demoShowTodaysAlbum() }
        case "artist-lacking":
            let page = ArtistDetailViewController(artist: ScreenshotSeeder.heroArtist)
            tabs.libraryNavigation.pushViewController(page, animated: false)
            Task { await page.demoShowLacking() }
        case "search-discover":
            tabs.show(.search)
            Task { await tabs.search.demoType("night", in: .discover) }
        case let screen where DiscoverRoutes.isRoute(screen):
            Task { await DiscoverRoutes.show(screen, "", in: tabs) }
        case "share-cards": Task { await saveShareCards() }
        default:
            MidgarLog.error("Demo: no screen is called \(route)", category: .ui)
        }
    }

    /// Leaves every card a person can share in the folder `cards` beside the walk's pictures, since what a picture cuts no
    /// label on a screen tells.
    private static func saveShareCards() async {
        guard let path = DemoMode.environment["LAYOUT_SHOTS"] else { return }
        let folder = URL(fileURLWithPath: path).appendingPathComponent("cards")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let session = ChartShareSession(viewModel: ChartsViewModel())
        for kind in ChartShareKind.allCases {
            for format in [StoryFormat.story, .post] {
                let request = ChartShareRequest(period: .year, kind: kind, format: format, themeIndex: 0)
                let card = await session.card(for: request)
                try? card?.pngData()?.write(to: folder.appendingPathComponent("\(kind.rawValue)-\(format).png"))
            }
        }
        let year = YearInMusicService.shared.compute(year: Calendar.listening.component(.year, from: Date()))
        let artwork = StoryArtwork.resolve(for: year)
        guard let theme = StoryTheme.all(for: year, artwork: artwork).first else { return }
        for slide in StorySlide.allCases {
            let card = StoryCardRenderer.makeImage(slide: slide, data: year, artwork: artwork, theme: theme)
            try? card?.pngData()?.write(to: folder.appendingPathComponent("year-\(slide).png"))
        }
    }
}
#endif
