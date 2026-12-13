import CarPlay
import FlaccyCore
import FlaccyEngine
import MidgarCore
import UIKit

/// Everything Flaccy shows in the car: Home, Albums, Artists, Playlists and, where the car takes a fifth tab,
/// Genres, plus the shared Now Playing screen. Lists are rebuilt from the library whenever it changes, and every row
/// that stands for a song shows the playing bars while that song plays.
@MainActor
final class CarPlayBrowser: NSObject {

    let interface: CPInterfaceController
    let artwork: CarPlayArtwork
    let player: AudioPlaying = AudioPlayer.shared
    lazy var nowPlaying = CarPlayNowPlaying(browser: self)

    let homeTab = CarPlayBrowser.tab(title: String(localized: "Home"), symbol: "house.fill")
    let albumsTab = CarPlayBrowser.tab(title: String(localized: "Albums"), symbol: "square.stack.fill")
    let artistsTab = CarPlayBrowser.tab(title: String(localized: "Artists"), symbol: "music.mic")
    let playlistsTab = CarPlayBrowser.tab(title: String(localized: "Playlists"), symbol: "music.note.list")
    let genresTab = CarPlayBrowser.tab(title: String(localized: "Genres"), symbol: "guitars.fill")

    private var songRows: [SongRow] = []
    private var observers: [NSObjectProtocol] = []
    private var refreshTask: Task<Void, Never>?
    private var homeTask: Task<Void, Never>?
    private(set) var albums: [Album] = []

    /// A row that plays one song, held weakly so a list that left the screen lets its rows go.
    private struct SongRow {
        weak var item: CPListItem?
        let fileURL: URL
    }

    init(interface: CPInterfaceController) {
        self.interface = interface
        artwork = CarPlayArtwork(scale: interface.carTraitCollection.displayScale)
        super.init()
    }

    var showsGenres: Bool { CPTabBarTemplate.maximumTabCount >= 5 }

    func start() {
        interface.delegate = self
        let tabs = [homeTab, albumsTab, artistsTab, playlistsTab] + (showsGenres ? [genresTab] : [])
        for tab in tabs { tab.emptyViewTitleVariants = [String(localized: "Loading your library…")] }
        let root = CPTabBarTemplate(templates: tabs)
        interface.setRootTemplate(root, animated: false, completion: nil)
        nowPlaying.install()
        observe()
        Task { [weak self] in
            await IntentLibrary.restoreSavedQueue()
            self?.nowPlaying.refresh()
        }
        refresh()
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        refreshTask?.cancel()
        homeTask?.cancel()
        artwork.cancelAll()
        nowPlaying.uninstall()
        songRows.removeAll()
    }

    /// Rebuilds every tab from the library, after the indexed library is read back when the phone app never opened.
    func refresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            let albums = await IntentLibrary.albums()
            guard let self, !Task.isCancelled else { return }
            await self.rebuild(albums: albums)
        }
    }

    private func rebuild(albums: [Album]) async {
        let started = DispatchTime.now().uptimeNanoseconds
        self.albums = albums
        let catalog = await Task.detached(priority: .userInitiated) {
            let sorted = CarPlayCatalog.albums(albums)
            return (albums: sorted, artists: CarPlayCatalog.artists(albums), genres: LibraryGenres.items(albums))
        }.value
        guard !Task.isCancelled else { return }
        fillAlbums(catalog.albums)
        fillArtists(catalog.artists)
        if showsGenres { fillGenres(catalog.genres) }
        await fillPlaylists()
        refreshHome()
        let milliseconds = (DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
        MidgarLog.info("CarPlay lists built: \(albums.count) albums in \(milliseconds) ms", category: .performance)
    }

    private func observe() {
        let center = NotificationCenter.default
        let reloads: [Notification.Name] = [Library.didUpdateNotification, Library.tracksRevised]
        for name in reloads {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleRefresh() }
            })
        }
        let playlistChanges: [Notification.Name] = [PlaylistWriter.didChange, SmartPlaylistLibrary.didChange]
        for name in playlistChanges {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { Task { await self?.fillPlaylists() } }
            })
        }
        observers.append(center.addObserver(forName: RecentContextStore.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshHome() }
        })
        let playback: [Notification.Name] = [AudioPlayer.trackDidChange, AudioPlayer.playbackStateDidChange, AudioPlayer.queueDidChange]
        for name in playback {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.markPlayingRows()
                    self?.nowPlaying.refresh()
                }
            })
        }
        observers.append(center.addObserver(forName: LovedTracksService.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.nowPlaying.refresh() }
        })
    }

    /// Waits for a burst of library updates (a scan posts several) to settle before rebuilding the lists once.
    private func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, !Task.isCancelled else { return }
            await self.rebuild(albums: Library.shared.albums)
        }
    }

    private func refreshHome() {
        homeTask?.cancel()
        homeTask = Task { [weak self] in
            guard let self else { return }
            let inputs = HomeFeedInputs.current()
            let feed = await Task.detached(priority: .userInitiated) { HomeFeedBuilder.build(inputs) }.value
            guard !Task.isCancelled else { return }
            self.fillHome(feed)
        }
    }

    /// Plays `tracks` from `index` (or shuffled), then shows Now Playing. An ended trial gets the same plain answer
    /// Siri gives instead of a paywall the driver cannot use.
    func play(_ tracks: [Track], at index: Int = 0, context: PlaybackContext?, shuffled: Bool = false) {
        guard allowsPlayback() else { return }
        guard !tracks.isEmpty else {
            MidgarLog.notice("CarPlay asked to play an empty list (\(context?.key ?? "no context"))", category: .playback)
            return
        }
        MidgarLog.info("CarPlay plays \(tracks.count) songs (\(context?.key ?? "no context"))", category: .playback)
        if shuffled {
            player.play(tracks.shuffled(), startingAt: 0, context: context)
        } else {
            player.play(tracks, startingAt: min(max(index, 0), tracks.count - 1), context: context)
        }
        player.saveQueueState()
        showNowPlaying()
    }

    func allowsPlayback() -> Bool {
        guard PurchaseManager.shared.allowsPlayback else {
            MidgarLog.notice("CarPlay play stopped: trial ended", category: .playback)
            alert(String(localized: "Your Flaccy trial has ended. Open Flaccy to keep listening."))
            return false
        }
        return true
    }

    func showNowPlaying() {
        guard !(interface.topTemplate is CPNowPlayingTemplate) else { return }
        interface.pushTemplate(CPNowPlayingTemplate.shared, animated: true, completion: nil)
    }

    func alert(_ message: String) {
        let ok = CPAlertAction(title: String(localized: "OK"), style: .cancel) { [weak self] _ in
            self?.interface.dismissTemplate(animated: true, completion: nil)
        }
        interface.presentTemplate(CPAlertTemplate(titleVariants: [message], actions: [ok]), animated: true, completion: nil)
    }

    func songRow(_ track: Track, detail: String?, handler: @escaping () -> Void) -> CPListItem {
        let item = CPListItem(text: track.title, detailText: detail)
        item.playingIndicatorLocation = .trailing
        item.isPlaying = player.currentTrack?.fileURL == track.fileURL
        item.handler = { _, completion in
            MainActor.assumeIsolated { handler() }
            completion()
        }
        songRows.append(SongRow(item: item, fileURL: track.fileURL))
        return item
    }

    func actionRow(_ title: String, symbol: String, detail: String? = nil, handler: @escaping () -> Void) -> CPListItem {
        let item = CPListItem(text: title, detailText: detail, image: UIImage(systemName: symbol))
        item.handler = { _, completion in
            MainActor.assumeIsolated { handler() }
            completion()
        }
        return item
    }

    func linkRow(_ title: String, detail: String?, handler: @escaping () -> Void) -> CPListItem {
        let item = CPListItem(text: title, detailText: detail, image: CarPlayArtwork.placeholder)
        item.accessoryType = .disclosureIndicator
        item.handler = { _, completion in
            MainActor.assumeIsolated { handler() }
            completion()
        }
        return item
    }

    func push(_ template: CPListTemplate) {
        interface.pushTemplate(template, animated: true, completion: nil)
    }

    private func markPlayingRows() {
        let playing = player.currentTrack?.fileURL
        songRows.removeAll { $0.item == nil }
        for row in songRows {
            let isPlaying = row.fileURL == playing
            if row.item?.isPlaying != isPlaying { row.item?.isPlaying = isPlaying }
        }
    }

    private static func tab(title: String, symbol: String) -> CPListTemplate {
        let template = CPListTemplate(title: title, sections: [])
        template.tabTitle = title
        template.tabImage = UIImage(systemName: symbol)
        return template
    }
}

extension CarPlayBrowser: CPInterfaceControllerDelegate {

    /// Stops decoding covers for a list once it is popped, not when another list is only pushed over it.
    nonisolated func templateDidDisappear(_ aTemplate: CPTemplate, animated: Bool) {
        MainActor.assumeIsolated {
            guard !interface.templates.contains(aTemplate) else { return }
            artwork.cancel(aTemplate)
        }
    }
}
