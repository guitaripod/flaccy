import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore
import UIKit

/// Home's feed on the TV: the one the iPhone and the Mac build, with the covers of its mixes.
nonisolated struct TVHome: Sendable {

    nonisolated struct Artist: Hashable, Sendable {
        let name: String
        let albums: Int
        let cover: TVCover
    }

    var feed: HomeFeed = .empty
    var mixCovers: [String: [Album]] = [:]
    var artists: [Artist] = []
    var rediscover: [Album] = []
}

/// The two shelves the TV has beside the iPhone's Home, so that a library nobody has played here yet is worth a look as well: the
/// artists with the most music, and albums from all over it, others every day.
nonisolated enum TVHomeShelves {

    private static let length = 14
    private static let fewestArtists = 5
    private static let fewestAlbums = 6

    static func artists(albums: [Album], roster: ArtistRoster) -> [TVHome.Artist] {
        var records: [String: [Album]] = [:]
        for album in albums where CatalogMatch.isSomebody(album.artist) { records[ArtistNames.key(album.artist), default: []].append(album) }
        let largest = records.values.sorted { one, other in
            let (songs, others) = (songs(in: one), songs(in: other))
            return songs == others ? one[0].artist < other[0].artist : songs > others
        }
        guard largest.count >= fewestArtists else { return [] }
        return largest.prefix(length).map { list in
            let name = roster.name(for: list[0].artist)
            let fullest = list.max { $0.tracks.count < $1.tracks.count } ?? list[0]
            return TVHome.Artist(name: name, albums: list.count, cover: .artist(name, album: .init(fullest)))
        }
    }

    /// Albums that are neither new nor just played, in an order that lasts a day.
    static func rediscover(albums: [Album], feed: HomeFeed, day: Int) -> [Album] {
        let known = Set(feed.recentlyAdded.map(\.id)).union(feed.jumpBackIn.flatMap(\.coverAlbums).map(\.id))
        let rest = albums.filter { !known.contains($0.id) }.map { (turn: turn(of: $0.id, day: day), album: $0) }
        guard rest.count >= fewestAlbums else { return [] }
        return rest.sorted { $0.turn < $1.turn }.prefix(length).map(\.album)
    }

    private static func songs(in albums: [Album]) -> Int { albums.reduce(0) { $0 + $1.tracks.count } }

    /// A number for an album that is the same all day and nothing like the day before (FNV-1a).
    private static func turn(of id: String, day: Int) -> UInt64 {
        "\(day)|\(id)".utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }
}

/// Builds Home off the main actor whenever something it shows may have changed, and drops a build a newer one has overtaken.
@MainActor
final class TVHomeModel {

    private(set) var home = TVHome()
    private(set) var hasLoaded = false
    var onUpdate: (() -> Void)?

    private var generation = 0
    private var pending: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    init() {
        let names: [Notification.Name] = [
            Library.didUpdateNotification, AudioPlayer.trackDidChange, AudioPlayer.playbackStateDidChange, AudioPlayer.queueDidChange,
            RecentContextStore.didChange, PurchaseManager.stateDidChange, ListenHistorySync.didChange,
        ]
        for name in names {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshSoon() }
            })
        }
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func refreshSoon() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            self?.build()
        }
    }

    func build() {
        guard !Library.shared.albums.isEmpty else { return }
        generation += 1
        let mine = generation
        let inputs = HomeFeedInputs.current()
        Task.detached(priority: .userInitiated) { [weak self] in
            let feed = HomeFeedBuilder.build(inputs)
            let index = HomeFeedBuilder.AlbumIndex(albums: inputs.albums)
            var covers: [String: [Album]] = [:]
            for mix in feed.mixes { covers[mix.id] = HomeFeedBuilder.coverAlbums(mix.tracks, index: index) }
            let day = Int(inputs.now.timeIntervalSinceReferenceDate / 86400)
            let home = TVHome(
                feed: feed, mixCovers: covers, artists: TVHomeShelves.artists(albums: inputs.albums, roster: inputs.roster),
                rediscover: TVHomeShelves.rediscover(albums: inputs.albums, feed: feed, day: day)
            )
            await self?.adopt(home, generation: mine)
        }
    }

    private func adopt(_ home: TVHome, generation mine: Int) {
        guard mine == generation else { return }
        self.home = home
        hasLoaded = true
        onUpdate?()
    }
}

/// One line at the top of Home when something about the server or the trial is worth knowing, and what pressing it does.
struct TVNotice {
    let content: TVOptionCell.Content
    var menu: (@MainActor () -> UIMenu)?
    let run: @MainActor () -> Void

    /// The most pressing thing there is to say, or nil.
    @MainActor
    static func current() -> TVNotice? {
        serverNotice() ?? readingNotice() ?? elsewhereNotice() ?? planNotice() ?? beginningNotice()
    }

    /// The way on for someone who has heard the sample album and has no server yet.
    @MainActor
    private static func beginningNotice() -> TVNotice? {
        guard !TVServerKeeper.shared.hasServer, !Library.shared.holdsOwnMusic else { return nil }
        return TVNotice(content: .init(symbol: "server.rack", title: TVServerCopy.connect, detail: TVServerCopy.pitch)) { TVRouter.shared.openConnect() }
    }

    /// Music that plays on another of the person's devices while this Apple TV is quiet, which pressing the line brings here.
    @MainActor
    private static func elsewhereNotice() -> TVNotice? {
        let service = PlayOnService.shared
        guard let card = service.offerCard else { return nil }
        let song = card.artist.isEmpty ? card.title : [card.title, card.artist].joinedByDots()
        let content = TVOptionCell.Content(
            symbol: card.symbol, title: PlayOnCopy.playHere(from: card.deviceName), detail: song, isBusy: card.isMovingHere, leadsOn: false
        )
        return TVNotice(content: content, menu: { elsewhereMenu(card, service) }) { service.bringHere(from: card.device) }
    }

    @MainActor
    private static func elsewhereMenu(_ card: PlayOnOfferCard, _ service: PlayOnService) -> UIMenu {
        UIMenu(title: card.deviceName, children: [
            UIAction(title: PlayOnCopy.playHere, image: UIImage(systemName: PlayOnCopy.playHereSymbol)) { _ in service.bringHere(from: card.device) },
            UIAction(title: PlayOnCopy.controlAction, image: UIImage(systemName: PlayOnCopy.controlSymbol)) { _ in service.control(card.device) },
            UIAction(title: PlayOnCopy.notNow, image: UIImage(systemName: "xmark")) { _ in service.declineOffer() },
        ])
    }

    @MainActor
    private static func serverNotice() -> TVNotice? {
        let keeper = TVServerKeeper.shared
        guard let name = keeper.serverName else { return nil }
        let status = FlaccyServerStatusStore.shared.status
        if keeper.removedFrom != nil {
            return TVNotice(content: .init(symbol: "person.badge.key", title: TVServerCopy.removedTitle(name), detail: TVServerCopy.removedBody)) {
                TVRouter.shared.openConnect()
            }
        }
        if isAway(status) {
            let copy = FailureCopy(.unreachable(server: name))
            return TVNotice(content: .init(symbol: "wifi.exclamationmark", title: copy.title, detail: copy.body)) { keeper.lookAgain() }
        }
        guard status.needsPerson, status != .notPro else { return nil }
        return TVNotice(content: .init(symbol: "exclamationmark.triangle", title: name, detail: status.statusLine)) { keeper.lookAgain() }
    }

    @MainActor
    private static func isAway(_ status: SyncStatus) -> Bool {
        if case .unreachable = status { return true }
        return FlaccyServerLibrary.record().map { RemoteAvailability.shared.isUnreachable(serverID: $0.id) } ?? false
    }

    @MainActor
    private static func readingNotice() -> TVNotice? {
        guard let progress = RemoteSyncStatus.shared.current, progress.isFirstSync else { return nil }
        return TVNotice(content: .init(
            symbol: "arrow.triangle.2.circlepath", title: TVServerCopy.readingTitle(progress.serverName),
            detail: TVServerCopy.readingLine(progress), isBusy: true, leadsOn: false
        )) {}
    }

    @MainActor
    private static func planNotice() -> TVNotice? {
        let manager = PurchaseManager.shared
        guard manager.hasLoadedEntitlements else { return nil }
        let title: String
        switch manager.state {
        case .expired: title = HomeCopy.keepListeningTitle
        case .secondLookReady: title = PaywallCopy.secondLookTitle
        case .trial(let days) where days <= TrialRunway.runwayBannerAtDaysRemaining: title = HomeCopy.keepListeningTitle
        case .trialNotStarted, .trial, .purchased: return nil
        }
        return TVNotice(content: .init(symbol: "sparkles", title: title, detail: PaywallCopy.statusLine(for: manager.state))) {
            TVRouter.shared.openPaywall()
        }
    }
}
