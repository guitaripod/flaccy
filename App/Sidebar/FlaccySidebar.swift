import FlaccyCore
import FlaccyEngine
import GRDB
import MidgarBoardUI
import MidgarCore
import MidgarOffers
import MidgarOffersUI
import MidgarPortal
import MidgarStage
import MidgarUI
import UIKit

/// The iPhone's sidebar over the first screen of each tab, listing `FlaccySidebarOutline`: a swipe from the left or
/// the bar button opens it, and the iPad keeps `PadSidebar`. A locked item opens the paywall counted as `sidebar`, and
/// a purchase made there goes on to where the item goes.
final class FlaccySidebar: NSObject {

    private typealias ID = FlaccySidebarOutline.Identifier

    private let sidebar: MidgarSidebar
    private weak var root: UIViewController?
    private weak var tabs: AppTabBarController?
    private weak var player: PlayerContainerViewController?
    private var playlists: [FlaccySidebarOutline.Place] = []
    private var server: FlaccySidebarOutline.Server?
    private var serverRecord: RemoteServerRecord?
    private var serverCount = 0
    private var recentAlbums: [FlaccySidebarOutline.Album] = []
    private var coverColours: [MidgarHeroColor]?
    private let floorSound = FlaccySidebarFloorSound()
    private var playlistObservation: AnyDatabaseCancellable?
    private var observers: [NSObjectProtocol] = []

    init(root: UIViewController, tabs: AppTabBarController, player: PlayerContainerViewController) {
        self.root = root
        self.tabs = tabs
        self.player = player
        let configuration = MidgarSidebarConfiguration(purchaseName: String(localized: "Flaccy Pro"), isStaged: { FlaccySidebar.isStaged })
        sidebar = MidgarSidebar(host: root, configuration: configuration)
        super.init()
        sidebar.delegate = self
    }

    /// Starts listening for the swipe and for what the sidebar lists, once the root's view is in its window.
    func install() {
        guard let tabs, let root else { return }
        sidebar.install()
        stacks.forEach { $0.delegate = self }
        playlistObservation = DatabaseManager.shared.observePlaylists { [weak self] records in
            self?.playlists = records.compactMap { record in record.id.map { FlaccySidebarOutline.playlist($0, named: record.name) } }
            self?.sidebar.reload()
        }
        observe([AudioPlayer.playbackStateDidChange, PurchaseManager.stateDidChange,
                 PurchaseManager.entitlementsDidLoad, FlaccyModelRegion.didChangeNotification, MidgarBugBoard.didChange, MidgarPasses.didChange]) { $0.sidebar.reload() }
        observe([AudioPlayer.trackDidChange]) { sidebar in
            sidebar.readRecentAlbums()
            sidebar.readCoverColours()
            sidebar.sidebar.reload()
        }
        observe([RemoteServers.didChange, FlaccyServerStatusStore.didChange]) { sidebar in
            sidebar.readServer()
            sidebar.sidebar.reload()
        }
        readServer()
        readRecentAlbums()
        readCoverColours()
        root.registerForTraitChanges([UITraitHorizontalSizeClass.self]) { [weak self] (_: UIViewController, _: UITraitCollection) in
            self?.widthChanged()
        }
        MidgarLog.debug("Sidebar installed over \(tabs.tabs.count) tabs", category: .ui)
    }

    /// Builds the panel a moment after the window first shows, and gives the first look when it is due.
    func warm() {
        sidebar.warm()
        sidebar.peekWhenDue()
        playWhenPosed()
    }

    /// Plays the saved queue on a Debug launch with `FLACCY_SIDEBAR_PLAY=1`, so an owner's floor (`FLACCY_SIDEBAR_PLAN=owned`)
    /// can be watched playing a song on a device.
    private func playWhenPosed() {
        #if DEBUG
        guard ProcessInfo.processInfo.environment["FLACCY_SIDEBAR_PLAY"] == "1", !AudioPlayer.shared.isPlaying else { return }
        AudioPlayer.shared.togglePlayPause()
        MidgarLog.notice("Sidebar: FLACCY_SIDEBAR_PLAY plays \(AudioPlayer.shared.currentTrack?.title ?? "nothing")", category: .ui)
        #endif
    }

    /// The app is going somewhere by its own hand, a link or a paywall it was asked for, so an open panel goes at once.
    func leave() {
        sidebar.leave()
    }

    private var stacks: [UINavigationController] {
        guard let tabs else { return [] }
        return [tabs.homeNavigation, tabs.libraryNavigation, tabs.discoverNavigation, tabs.recapNavigation, tabs.searchNavigation]
    }

    private var presenter: UIViewController? { root }

    private func observe(_ names: [Notification.Name], _ act: @escaping @MainActor (FlaccySidebar) -> Void) {
        for name in names {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    act(self)
                }
            })
        }
    }

    private func widthChanged() {
        sidebar.widthChanged()
        for stack in stacks {
            if let first = stack.viewControllers.first { sidebar.offerButton(on: first) }
        }
    }

    /// The connected Flaccy Server, read when the servers or the sync status change rather than each time the panel
    /// rests, since its song count is a query.
    private func readServer() {
        let records = (try? DatabaseManager.shared.fetchRemoteServers()) ?? []
        serverCount = records.count
        let store = FlaccyServerStatusStore.shared
        let connected = ServerSyncService.engine.connectedServer?.url.absoluteString
        guard store.isConnected, let record = records.first(where: { $0.isFlaccyServer && $0.baseURL == connected }) else {
            server = nil
            serverRecord = nil
            return
        }
        let songs = (try? DatabaseManager.shared.fetchRemoteSongCounts())?[record.id] ?? 0
        serverRecord = record
        let row = FlaccyServerRowModel(status: store.status, songCount: songs, deviceCount: store.deviceCount)
        server = FlaccySidebarOutline.Server(name: record.name, status: store.status, row: row)
    }

    /// The albums played last, read when the song changes rather than each time the panel rests, since it is a query.
    private func readRecentAlbums() {
        let albums = (try? DatabaseManager.shared.recentlyPlayedAlbums(limit: FlaccySidebarOutline.coversInHand, since: .distantPast)) ?? []
        recentAlbums = albums.map { FlaccySidebarOutline.Album(title: $0.albumTitle, artist: $0.artist) }
    }

    /// The playing song's cover colours, worked out off the main thread (and shared with Now Playing's cache) when the
    /// song changes, for the floor to play it in.
    private func readCoverColours() {
        guard let track = AudioPlayer.shared.currentTrack else {
            coverColours = nil
            return
        }
        let key = "\(track.albumTitle)\0\(track.artist)"
        ArtworkPaletteExtractor.palette(for: track.artwork, cacheKey: key, fallbackSeed: "\(track.title)\(track.artist)") { [weak self] palette in
            guard let self, AudioPlayer.shared.currentTrack?.fileURL == track.fileURL else { return }
            let colours = PaywallHeroStage.colours(of: palette)
            guard colours != coverColours else { return }
            coverColours = colours
            sidebar.reload()
        }
    }

    private var facts: FlaccySidebarOutline.Facts {
        let manager = PurchaseManager.shared
        let audio = AudioPlayer.shared
        var facts = FlaccySidebarOutline.Facts(state: Self.posedState ?? manager.state)
        facts.allowsPlayback = manager.allowsPlayback
        facts.lifetime = manager.lifetimeOfferToPresent
        if let track = audio.currentTrack {
            facts.song = FlaccySidebarOutline.Song(
                title: track.title, artist: track.artist, elapsed: audio.currentTime,
                duration: audio.duration > 0 ? audio.duration : track.duration, isPlaying: audio.isPlaying,
                art: FlaccySidebarOutline.coverArt(album: track.albumTitle, artist: track.artist)
            )
        }
        facts.recentAlbums = recentAlbums
        facts.playlists = playlists
        facts.makesPlaylists = FlaccyModelRegion.modelsAvailable
        facts.server = server
        facts.offersServerSetup = FlaccyServerNudge.isVisible(serverCount: serverCount)
        facts.version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        facts.coverColours = coverColours
        facts.board = StorePicture.isBeingTaken ? nil : MidgarBugBoard.sidebarItem()
        facts.passes = StorePicture.isBeingTaken ? nil : MidgarPassDoor.sidebarItem()
        return facts
    }

    private func go(to item: MidgarSidebarItem) {
        guard let tabs, !MidgarBugBoard.open(sidebarItem: item.id), !MidgarPassDoor.open(sidebarItem: item.id, from: presenter) else { return }
        let prefix = PadSidebar.Identifier.playlistPrefix
        if let destination = AppTabBarController.Destination(rawValue: item.id) {
            tabs.show(destination)
            tabs.selectedNavigation.popToRootViewController(animated: false)
        } else if let segment = LibraryViewModel.Segment.allCases.first(where: { PadSidebar.Identifier.pivot($0) == item.id }) {
            tabs.showLibrary(segment)
        } else if let album = FlaccySidebarOutline.album(of: item.id) {
            openAlbum(album)
        } else if item.id.hasPrefix(prefix), let id = Int64(item.id.dropFirst(prefix.count)) {
            tabs.showLibrary(.playlists)
            tabs.pushOnSelected(PlaylistDetailViewController(playlistId: id, playlistName: item.title))
        } else {
            open(item.id)
        }
    }

    /// An album from the shelf, opened on the tab in front as the Library opens one.
    private func openAlbum(_ shelved: FlaccySidebarOutline.Album) {
        guard let tabs else { return }
        guard let album = AlbumLookup.album(titled: shelved.title, by: [shelved.artist], in: Library.shared.albums) else {
            return MidgarLog.notice("Sidebar album is no longer in the library", category: .ui)
        }
        tabs.pushOnSelected(AlbumDetailViewController(album: album))
    }

    private func open(_ id: String) {
        guard let tabs, let presenter else { return }
        switch id {
        case ID.nowPlaying:
            if !AudioPlayer.shared.isPlaying { AudioPlayer.shared.togglePlayPause() }
            player?.expand()
        case PadSidebar.Identifier.wantlist: tabs.pushOnSelected(WantlistViewController())
        case PadSidebar.Identifier.listeningGuide: tabs.pushOnSelected(ListeningGuideViewController())
        case ID.yearInMusic: presenter.present(YearInMusicViewController(), animated: true)
        case ID.equalizer: presenter.present(EqualizerViewController.makePresented(), animated: true)
        case ID.playlistMaker: _ = PlaylistMakerViewController.present(from: presenter)
        case ID.wifiTransfer: WiFiTransferViewController.present(from: presenter)
        case ID.settings: openSettings()
        case ID.server: openSettings(at: serverRecord)
        case ID.serverSetup: ServerSetupGuideViewController.presentClosable(from: presenter)
        case ID.pro: PaywallViewController.presentSheet(from: presenter, placement: .sidebar)
        default: MidgarLog.error("Sidebar item \(id) has nowhere to go", category: .ui)
        }
    }

    private func openSettings(at record: RemoteServerRecord? = nil) {
        guard let tabs, let presenter else { return }
        let settings = SettingsViewController.makePresented(library: tabs.library)
        if let record { settings.pushViewController(FlaccyServerDetailViewController(record: record), animated: false) }
        presenter.present(settings, animated: true)
    }

    /// A launch that drives itself (a screenshot world, an exercise, a route) never spends the first look.
    /// The plan a Debug launch poses the sidebar in (`FLACCY_SIDEBAR_PLAN=new|trial|expired|owned`), so its stage at the
    /// top and its light at the floor can be looked at whatever this copy holds.
    private static var posedState: EntitlementState? {
        #if DEBUG
            switch ProcessInfo.processInfo.environment["FLACCY_SIDEBAR_PLAN"] {
            case "new": .trialNotStarted
            case "trial": .trial(daysRemaining: 5)
            case "expired": .expired
            case "owned": .purchased(.lifetime)
            default: nil
            }
        #else
            nil
        #endif
    }

    nonisolated static var isStaged: Bool {
        #if DEBUG
        let staged = ["--seed-screenshots", "--show-screen", "--show-showcase"]
        return DebugLaunch.arguments.contains { staged.contains($0) || $0.hasPrefix("--exercise") || $0.hasPrefix("--shot") }
            || ProcessInfo.processInfo.environment["FLACCY_ROUTE"] != nil
        #else
        return false
        #endif
    }
}

extension FlaccySidebar: MidgarSidebarDelegate {

    func sidebarContent(_ sidebar: MidgarSidebar) -> MidgarSidebarContent {
        let content = FlaccySidebarOutline.content(facts)
        return PurchaseManager.shared.welcomesOffers ? content.wearingOffer() : content
    }

    func sidebarStandingItem(_ sidebar: MidgarSidebar) -> String? {
        guard let tabs else { return nil }
        switch tabs.selectedNavigation {
        case tabs.libraryNavigation: return PadSidebar.Identifier.pivot(tabs.library.viewModel.currentSegment)
        case tabs.homeNavigation: return FlaccySidebarOutline.home.id
        case tabs.discoverNavigation: return FlaccySidebarOutline.discover.id
        case tabs.recapNavigation: return FlaccySidebarOutline.recap.id
        case tabs.searchNavigation: return FlaccySidebarOutline.search.id
        default: return nil
        }
    }

    /// The first screen of the tab in front, at rest, with the player docked and nothing presented over it.
    func sidebarFront(_ sidebar: MidgarSidebar) -> UIViewController? {
        guard let tabs, let root, root.presentedViewController == nil, player?.isDocked == true else { return nil }
        let stack = tabs.selectedNavigation
        guard stack.viewControllers.count == 1, stack.transitionCoordinator == nil else { return nil }
        return stack.topViewController
    }

    func sidebar(_ sidebar: MidgarSidebar, didSelect item: MidgarSidebarItem) {
        go(to: item)
    }

    func sidebar(_ sidebar: MidgarSidebar, didSelectLocked item: MidgarSidebarItem) {
        guard let presenter else { return }
        PaywallViewController.presentSheet(from: presenter, placement: .sidebar) { [weak self] in self?.go(to: item) }
    }

    func sidebarDidSelectHeader(_ sidebar: MidgarSidebar) {
        openSettings()
    }

    func sidebarDidSelectFooter(_ sidebar: MidgarSidebar) {
        openSettings()
    }

    func sidebarFloorSound(_ sidebar: MidgarSidebar) -> MidgarHeroSound? {
        floorSound.sound()
    }

    func sidebarDidClose(_ sidebar: MidgarSidebar) {
        floorSound.forget()
    }

    func sidebarYieldsToSystem(_ sidebar: MidgarSidebar) -> Bool {
        guard let root else { return true }
        return MidgarSidebar.padRule(root.traitCollection)
    }

    func sidebar(_ sidebar: MidgarSidebar, imageFor art: MidgarSidebarArt) async -> UIImage? {
        guard let cover = FlaccySidebarOutline.cover(of: art) else { return nil }
        let cache = AlbumArtworkCache.shared
        if cover.isThumbnail {
            return await withCheckedContinuation { continuation in
                cache.loadThumbnail(forAlbum: cover.album, artist: cover.artist) { continuation.resume(returning: $0) }
            }
        }
        if let cached = cache.nowPlayingArtwork(forAlbum: cover.album, artist: cover.artist) { return cached }
        return await withCheckedContinuation { continuation in
            cache.loadNowPlayingArtwork(forAlbum: cover.album, artist: cover.artist) { continuation.resume(returning: $0) }
        }
    }
}

extension FlaccySidebar: UINavigationControllerDelegate {

    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        sidebar.offerButton(on: viewController)
    }

    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        guard navigationController.viewControllers.first === viewController else { return }
        sidebar.peekWhenDue()
    }
}
