#if DEBUG && os(iOS)
import FlaccyCore
import MidgarCore
import UIKit

/// Walks every list the library feeds over whatever music is on the device: Home, each Library
/// segment, every album page, every artist page with its Appears On shelf, Search for a spread of
/// letters, and Watch sync. A list that holds one identifier twice raises inside UIKit, so a walk
/// that reaches its end means none did. Logs `LIBRARY WALK PASSED` with the counts.
///
/// Launch with `--exercise-library-walk` after copying a library into Documents. `FLACCY_LANDSCAPE=1`
/// walks in landscape. `FLACCY_WALK_END` leaves the app on one screen for a capture: `home`,
/// `albums`, `songs`, `artists`, `album:<title>`, `artist:<name>` (the first one when no name is given; `artist-lacking:<name>`
/// stands at the records of theirs the library does not have), `home:today`, `search:<query>` (`search-discover:<query>` asks Discover), `recap`, `settings`,
/// `equalizer`, `paywall`, `player`, `queue` and `play-on` (the full player over whatever is queued, playing nothing),
/// `now-playing:<album title>`, which plays that album and opens the full player, `now-playing-background`, the sheet that
/// changes what is behind it, or one of `DiscoverRoutes`.
///
/// `--show-screen` skips the walk and goes straight to that screen, which is how a screen is put up for a capture
/// on a real device, where the demo routes do not exist: `FLACCY_ARGS=--show-screen FLACCY_WALK_END=equalizer`.
/// `FLACCY_TEXT_SIZE=AccessibilityXXXL` (the end of a `UIContentSizeCategory` name) sets the text size for the
/// launch, which a device offers no other way to script.
@MainActor
enum LibraryWalkExercise {

    static let launchArgument = "--exercise-library-walk"
    static let showArgument = "--show-screen"

    static func runIfRequested(window: UIWindow, tabs: AppTabBarController, player: PlayerContainerViewController) {
        if DebugLaunch.arguments.contains(showArgument) {
            Task { await show(window: window, tabs: tabs, player: player) }
        } else if DebugLaunch.arguments.contains(launchArgument) {
            Task { await run(window: window, tabs: tabs, player: player) }
        }
    }

    private static func show(window: UIWindow, tabs: AppTabBarController, player: PlayerContainerViewController) async {
        prepare(window)
        await waitForLoadedLibrary()
        let screen = ProcessInfo.processInfo.environment["FLACCY_WALK_END"]
        await end(on: screen, tabs: tabs, player: player)
        MidgarLog.info("LibraryWalk: showing \(screen ?? "nothing") over \(Library.shared.albums.count) albums", category: .general)
    }

    /// Turns the scene and sets the text size the launch asked for.
    private static func prepare(_ window: UIWindow) {
        let environment = ProcessInfo.processInfo.environment
        if environment["FLACCY_LANDSCAPE"] == "1" {
            window.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) // duo-audit:ignore DEBUG-only exercise flag that rotates the scene for captures
        }
        if let size = environment["FLACCY_TEXT_SIZE"] {
            window.traitOverrides.preferredContentSizeCategory = UIContentSizeCategory(rawValue: "UICTContentSizeCategory" + size)
        }
    }

    private static func run(window: UIWindow, tabs: AppTabBarController, player: PlayerContainerViewController) async {
        prepare(window)
        await waitForSettledLibrary()
        let albums = Library.shared.albums
        MidgarLog.info("LibraryWalk: \(albums.count) albums, \(Library.shared.allTracks.count) tracks", category: .general)

        tabs.show(.home)
        await pause(1.5)

        let navigation = tabs.libraryNavigation
        tabs.show(.library)
        for segment in [LibraryViewModel.Segment.albums, .songs, .artists, .playlists] {
            tabs.library.select(segment: segment)
            await pause(0.4)
        }
        tabs.library.select(segment: .albums)

        for album in albums {
            navigation.pushViewController(AlbumDetailViewController(album: album), animated: false)
            await pause(0.15)
            navigation.popToRootViewController(animated: false)
        }

        let artists = tabs.library.viewModel.artists
        for artist in artists {
            navigation.pushViewController(ArtistDetailViewController(artist: artist.name), animated: false)
            await pause(0.15)
            navigation.popToRootViewController(animated: false)
        }

        tabs.show(.search)
        for query in ["a", "e", "the", "abbey", "greatest", "東", "🌊", "1"] {
            tabs.search.demoSearch(query: query)
            await pause(0.3)
        }

        tabs.show(.library)
        navigation.pushViewController(WatchSyncViewController(), animated: false)
        await pause(1)
        navigation.popToRootViewController(animated: false)

        guard everySongLeadsToItsAlbum() else { return }
        MidgarLog.info("LIBRARY WALK PASSED: \(albums.count) album pages, \(artists.count) artist pages", category: .general)
        await end(on: ProcessInfo.processInfo.environment["FLACCY_WALK_END"], tabs: tabs, player: player)
    }

    /// Whether each song finds the album that holds it, and finds an album again by its names alone, as a song whose
    /// file moved must. Reads at most `songsChecked` songs spread over the library and logs the longest look.
    private static func everySongLeadsToItsAlbum() -> Bool {
        let library = Library.shared
        let songs = library.allTracks
        var longest = Duration.zero
        var lost: [String] = []
        for index in stride(from: 0, to: songs.count, by: max(1, songs.count / songsChecked)) {
            let song = songs[index]
            var found: Album?
            longest = max(longest, ContinuousClock().measure { found = library.album(holding: song) })
            let holds = found?.tracks.contains { $0.fileURL == song.fileURL } ?? false
            let named = AlbumLookup.album(titled: song.albumTitle, by: [song.credit, song.artist], in: library.albums)
            if !holds || named == nil { lost.append("\(song.title) by \(song.artist) on \(song.albumTitle)") }
        }
        guard lost.isEmpty else {
            MidgarLog.error("LIBRARY WALK FAILED: \(lost.count) songs lead to no album, such as \(lost.prefix(3).joined(separator: "; "))", category: .general)
            return false
        }
        MidgarLog.info("LibraryWalk: every song leads to its album, the longest look took \(longest)", category: .general)
        return true
    }

    private static let songsChecked = 1_000

    /// Leaves the app on the screen `FLACCY_WALK_END` names, for a capture after the walk.
    private static func end(on screen: String?, tabs: AppTabBarController, player: PlayerContainerViewController) async {
        guard let screen else { return }
        let navigation = tabs.libraryNavigation
        let (kind, value) = screen.split(separator: ":", maxSplits: 1).map(String.init).pair
        switch kind {
        case "home":
            tabs.show(.home)
            if value == "today" { await tabs.home.demoShowTodaysAlbum() }
        case "albums", "songs", "artists":
            tabs.show(.library)
            tabs.library.select(segment: kind == "albums" ? .albums : kind == "songs" ? .songs : .artists)
        case "album":
            tabs.show(.library)
            guard let album = Library.shared.albums.first(where: { $0.title == value }) ?? Library.shared.albums.first else { return }
            navigation.pushViewController(AlbumDetailViewController(album: album), animated: false)
        case "artist", "artist-lacking":
            tabs.show(.library)
            guard let name = value.isEmpty ? tabs.library.viewModel.artists.first?.name : value else { return }
            let page = ArtistDetailViewController(artist: name)
            navigation.pushViewController(page, animated: false)
            if kind == "artist-lacking" { await page.demoShowLacking() }
        case "search", "search-discover":
            tabs.show(.search)
            await tabs.search.demoType(value, in: kind == "search" ? .library : .discover)
        case "recap":
            tabs.show(.recap)
        case "settings":
            let settings = SettingsViewController.makePresented(library: tabs.library)
            tabs.present(settings, animated: false)
            if value == "end" { await scrollToEnd(of: settings) }
            if value == "plan" { (settings.viewControllers.first as? SettingsViewController)?.open(.plan) }
        case "equalizer":
            EqualizerEngine.shared.start()
            tabs.present(EqualizerViewController.makePresented(), animated: false)
        case "paywall":
            PaywallViewController.presentSheet(from: tabs)
        case "cover-search":
            let tracks = Library.shared.albums.first?.tracks ?? []
            let subject = ArtworkSubject(playlistId: 0, name: "Cover Search", tracks: tracks)
            let editor = ArtworkEditorViewController.present(for: subject, from: tabs)
            await pause(1.5)
            editor.focusSearchField()
        case "artwork":
            guard let album = Library.shared.albums.first else { return }
            let editor = ArtworkEditorViewController.present(for: ArtworkSubject(album: album), from: tabs)
            if !value.isEmpty { editor.debugSearchOnline(value) }
        case "player":
            player.expand()
        case "play-on":
            player.expandShowingPlayOn()
        case "queue":
            player.expandShowingQueue()
        case "behind-the-song":
            player.expandShowingBehindTheSong(card: BehindTheSongCard(rawValue: value))
        case "now-playing":
            guard let album = Library.shared.albums.first(where: { $0.title == value }) ?? Library.shared.albums.first else { return }
            AudioPlayer.shared.play(album.tracks, startingAt: 0)
            await pause(0.8)
            player.expand()
        case "now-playing-background":
            player.expandShowingBackdropPicker(ProcessInfo.processInfo.environment)
        case let screen where DiscoverRoutes.isRoute(screen):
            await DiscoverRoutes.show(screen, value, in: tabs)
        default:
            MidgarLog.error("LibraryWalk: unknown FLACCY_WALK_END \(screen)", category: .general)
        }
    }

    /// Scrolls a presented list to its last row, for a capture of what sits at the foot of it.
    private static func scrollToEnd(of presented: UIViewController) async {
        await pause(0.6)
        let content = (presented as? UINavigationController)?.topViewController ?? presented
        guard let list = content.view as? UIScrollView ?? content.view.firstDescendant(of: UIScrollView.self) else { return }
        list.layoutIfNeeded()
        let end = list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom
        list.setContentOffset(CGPoint(x: 0, y: max(end, -list.adjustedContentInset.top)), animated: false)
    }

    /// Returns once the library has albums and has stopped loading for two seconds running, or
    /// after three minutes, so a first scan of a large library finishes before the walk starts.
    private static func waitForSettledLibrary() async {
        var quietTicks = 0
        for _ in 0..<360 {
            let busy = Library.shared.isLoading || Library.shared.albums.isEmpty
            quietTicks = busy ? 0 : quietTicks + 1
            if quietTicks >= 4 { return }
            await pause(0.5)
        }
        MidgarLog.error("LibraryWalk: the library never settled", category: .general)
    }

    /// Returns once the library has stopped loading, or after thirty seconds. A library with nothing in it counts:
    /// the empty screens are screens too.
    private static func waitForLoadedLibrary() async {
        await pause(1.5)
        for _ in 0..<60 where Library.shared.isLoading { await pause(0.5) }
        await pause(1)
    }

    private static func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }
}

private extension Array where Element == String {
    var pair: (String, String) { (first ?? "", count > 1 ? self[1] : "") }
}

private extension UIView {
    /// The nearest view of a kind below this one.
    func firstDescendant<View: UIView>(of kind: View.Type) -> View? {
        for subview in subviews {
            if let match = subview as? View { return match }
        }
        for subview in subviews {
            if let match = subview.firstDescendant(of: kind) { return match }
        }
        return nil
    }
}
#endif
