import CarPlay
import FlaccyCore
import FlaccyEngine
import GRDB
import MidgarCore
import UIKit

/// Flaccy in the car: Home, Albums, Artists and Playlists as CarPlay lists over the library, queue, history and trial
/// the phone uses, and the system's Now Playing screen with shuffle, repeat, Up Next and the playing album.
final class CarPlayBrowser: NSObject {

    private static let reloadDelay: Duration = .seconds(1)

    let interface: CPInterfaceController
    let covers: CarPlayCovers
    let player: AudioPlaying = AudioPlayer.shared
    private(set) var catalog: CarPlayCatalog?

    let home = CarPlayBrowser.tab(CarPlayCopy.home, symbol: "house")
    let albums = CarPlayBrowser.tab(CarPlayCopy.albums, symbol: "square.stack")
    let artists = CarPlayBrowser.tab(CarPlayCopy.artists, symbol: "music.mic")
    let playlists = CarPlayBrowser.tab(CarPlayCopy.playlists, symbol: "music.note.list")

    private var observers: [NSObjectProtocol] = []
    private var playlistWatch: AnyDatabaseCancellable?
    private var reloadTask: Task<Void, Never>?
    private var coverTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var trackRows: [TrackRow] = []

    /// A song's row on an open page, held weakly, so the playing mark can move with the song.
    private struct TrackRow {
        let url: URL
        weak var item: CPListItem?
    }

    init(interface: CPInterfaceController) {
        self.interface = interface
        self.covers = CarPlayCovers(scale: interface.carTraitCollection.displayScale)
        super.init()
    }

    func start() {
        MidgarLog.info("CarPlay connected, \(CPListTemplate.maximumItemCount) rows and \(CPListTemplate.maximumSectionCount) sections a list", category: .playback)
        for tab in [home, albums, artists, playlists] {
            tab.emptyViewTitleVariants = [CarPlayCopy.gettingLibraryReady]
        }
        let root = CPTabBarTemplate(templates: [home, albums, artists, playlists])
        interface.setRootTemplate(root, animated: false, completion: nil)
        configureNowPlaying()
        observe()
        Task {
            await IntentLibrary.restoreSavedQueue()
            await reload()
        }
    }

    func stop() {
        MidgarLog.info("CarPlay disconnected", category: .playback)
        reloadTask?.cancel()
        coverTasks.values.forEach { $0.cancel() }
        coverTasks.removeAll()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        playlistWatch?.cancel()
        playlistWatch = nil
        CPNowPlayingTemplate.shared.remove(self)
    }

    private static func tab(_ title: String, symbol: String) -> CPListTemplate {
        let template = CPListTemplate(title: title, sections: [])
        template.tabTitle = title
        template.tabImage = UIImage(systemName: symbol)
        return template
    }

    private func observe() {
        let center = NotificationCenter.default
        let reloads = [Library.didUpdateNotification, RecentContextStore.didChange, SmartPlaylistLibrary.didChange]
        for name in reloads {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleReload() }
            })
        }
        for name in [AudioPlayer.trackDidChange, AudioPlayer.playbackStateDidChange] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.markPlaying() }
            })
        }
        var first = true
        playlistWatch = DatabaseManager.shared.observePlaylists { [weak self] _ in
            guard !first else {
                first = false
                return
            }
            self?.scheduleReload()
        }
    }

    /// Gathers the library again a moment after it last changed, so a scan that posts many updates rebuilds once.
    private func scheduleReload() {
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            try? await Task.sleep(for: Self.reloadDelay)
            guard !Task.isCancelled else { return }
            await self?.reload()
        }
    }

    private func reload() async {
        _ = await IntentLibrary.tracks()
        let inputs = HomeFeedInputs.current()
        let started = ContinuousClock.now
        let built = await Task.detached(priority: .userInitiated) { CarPlayCatalog.build(inputs) }.value
        guard !Task.isCancelled else { return }
        catalog = built
        MidgarLog.info(
            "CarPlay catalog: \(built.trackCount) songs, \(built.albums.count) albums, \(built.artists.count) artists, \(built.playlists.count) playlists in \(ContinuousClock.now - started)",
            category: .playback
        )
        showHome(built)
        showAlbums(built)
        showArtists(built)
        showPlaylists(built)
    }

    func row(_ text: String, detail: String? = nil, image: UIImage? = nil, opens: Bool = false, action: @escaping () -> Void) -> CPListItem {
        let item = CPListItem(text: text, detailText: detail, image: image, accessoryImage: nil, accessoryType: opens ? .disclosureIndicator : .none)
        item.handler = { _, done in
            MainActor.assumeIsolated { action() }
            done()
        }
        return item
    }

    func symbol(_ name: String) -> UIImage? {
        UIImage(systemName: name)
    }

    func coverRow(_ text: String, detail: String?, cover: CarPlayCover?, opens: Bool, action: @escaping () -> Void) -> (CPListItem, CarPlayCover?) {
        let image = cover.flatMap(covers.cached) ?? covers.placeholder
        return (row(text, detail: detail, image: image, opens: opens, action: action), cover)
    }

    func trackRow(_ track: Track, detail: String?, action: @escaping () -> Void) -> CPListItem {
        let item = row(track.title, detail: detail, action: action)
        item.playingIndicatorLocation = .trailing
        item.isPlaying = player.currentTrack?.fileURL == track.fileURL
        trackRows.append(TrackRow(url: track.fileURL, item: item))
        return item
    }

    /// Puts pictures on `rows` for `template`, dropping the loads an earlier fill of the same page left running.
    func fillCovers(_ rows: [(CPListItem, CarPlayCover?)], on template: CPTemplate) {
        let pending = rows.compactMap { row, cover in cover.map { (row: row, cover: $0) } }
        let key = ObjectIdentifier(template)
        coverTasks[key]?.cancel()
        coverTasks[key] = Task { [covers] in
            await covers.fill(pending) { item, image in item.setImage(image) }
        }
    }

    func push(_ template: CPTemplate) {
        interface.pushTemplate(template, animated: true, completion: nil)
    }

    private func markPlaying() {
        trackRows.removeAll { $0.item == nil }
        let playing = player.currentTrack?.fileURL
        for row in trackRows {
            row.item?.isPlaying = row.url == playing
        }
    }

    /// Starts `tracks` the way the phone's lists do, unless the trial has ended, which the car says in words instead
    /// of a paywall nobody can buy through while driving.
    func start(_ tracks: [Track], at index: Int = 0, context: PlaybackContext?, shuffled: Bool = false) {
        guard !tracks.isEmpty, allowsPlayback() else { return }
        MidgarLog.info("CarPlay plays \(tracks.count) songs from \(index)\(shuffled ? " shuffled" : "") (\(context?.key ?? "no context"))", category: .playback)
        if shuffled {
            player.play(tracks.shuffled(), startingAt: 0, context: context)
        } else {
            player.play(tracks, startingAt: min(index, tracks.count - 1), context: context)
        }
        player.saveQueueState()
        showNowPlaying()
    }

    func startStation(_ begin: @escaping (AudioPlaying) -> Void, named name: String) {
        guard allowsPlayback() else { return }
        MidgarLog.info("CarPlay starts \(name)", category: .playback)
        begin(player)
        showNowPlaying()
    }

    func allowsPlayback() -> Bool {
        guard !PurchaseManager.shared.allowsPlayback else { return true }
        MidgarLog.notice("CarPlay play refused: trial ended", category: .playback)
        guard interface.presentedTemplate == nil else { return false }
        let alert = CPAlertTemplate(titleVariants: [CarPlayCopy.trialEnded], actions: [
            CPAlertAction(title: CarPlayCopy.ok, style: .cancel) { [weak self] _ in
                MainActor.assumeIsolated { self?.interface.dismissTemplate(animated: true, completion: nil) }
            }
        ])
        interface.presentTemplate(alert, animated: true, completion: nil)
        return false
    }

    func showNowPlaying() {
        let nowPlaying = CPNowPlayingTemplate.shared
        if interface.topTemplate === nowPlaying { return }
        if interface.templates.contains(where: { $0 === nowPlaying }) {
            interface.pop(to: nowPlaying, animated: true, completion: nil)
        } else {
            push(nowPlaying)
        }
    }
}
