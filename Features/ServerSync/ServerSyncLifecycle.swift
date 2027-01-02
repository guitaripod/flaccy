import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore
import Network

/// Starts the sync engine and keeps it told about the app's moments: launch, foreground and background, the network path, the
/// purchase state, and the server's live channel. The app delegates call `launched()`, `becameActive()` and
/// `enteredBackground()`; the Add and detail screens call `connected()` and `disconnected()`. The live channel stays open in the
/// background while Play On needs it: always on a Mac, and on an iPhone or iPad while it plays.
@MainActor
final class ServerSyncLifecycle {

    static let shared = ServerSyncLifecycle()
    static let changesDidArrive = Notification.Name("ServerSyncChangesDidArrive")

    private let engine = ServerSyncService.engine
    private var pathMonitor: NWPathMonitor?
    private var liveChannel: FlaccyServerLiveChannel?
    private var liveChannelOwner: String?
    private var observers: [NSObjectProtocol] = []
    private var isActive = false
    private var hasLaunched = false

    func launched() {
        guard !hasLaunched else { return }
        hasLaunched = true
        ServerSyncEntitlement.shared.set(PurchaseManager.shared.includesServerSync)
        FlaccyServerStatusStore.shared.start()
        PlayOnService.shared.launched()
        PlayOnHandoff.shared.start()
        observePurchases()
        startPathMonitor()
        Task { [engine] in
            await engine.setChangeHandler { changes in
                Task { @MainActor in ServerSyncLifecycle.shared.deliver(changes) }
            }
            await engine.launched()
        }
    }

    func becameActive() {
        isActive = true
        Task { await engine.foregrounded() }
        refreshLiveChannel()
        if liveChannel == nil { Task { await ServerJoinRequests.shared.refresh() } }
        #if !os(tvOS)
        addMusicIfMissing()
        #endif
    }

    func enteredBackground() {
        isActive = false
        PlayOnMemory.touch()
        Task { await engine.backgrounded() }
        refreshLiveChannel()
    }

    func connected() {
        Task { await engine.foregrounded() }
        refreshLiveChannel()
    }

    /// Play On started or stopped needing the channel with the app in the background.
    func playOnNeedsChanged() {
        refreshLiveChannel()
    }

    func disconnected() {
        stopLiveChannel()
    }

    /// A server whose music could not be added when the person connected, for want of a network or a Keychain, is added the next time
    /// the app comes forward.
    private func addMusicIfMissing() {
        guard let server = ServerSyncService.engine.connectedServer, !FlaccyServerLibrary.isThisDevicesOwn(server.url),
              FlaccyServerLibrary.record() == nil
        else { return }
        Task {
            do {
                try await FlaccyServerLibrary.register(ServerSetupConnection(serverName: server.name, baseURL: server.url, pin: server.pin))
            } catch {
                MidgarLog.error("Adding the music of \(server.name) failed: \(error.localizedDescription)", category: .sync)
            }
        }
    }

    private func observePurchases() {
        let center = NotificationCenter.default
        for name in [PurchaseManager.stateDidChange, PurchaseManager.entitlementsDidLoad] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.entitlementMayHaveChanged() }
            })
        }
    }

    private func entitlementMayHaveChanged() {
        let granted = PurchaseManager.shared.includesServerSync
        guard ServerSyncEntitlement.shared.set(granted) else { return }
        MidgarLog.info("Sync entitlement changed: \(granted ? "on" : "off")", category: .sync)
        Task { await engine.syncNow() }
        refreshLiveChannel()
    }

    private func startPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [engine] path in
            let online = path.status == .satisfied
            Task { await engine.reachabilityChanged(isOnline: online) }
        }
        monitor.start(queue: DispatchQueue(label: "cc.midgarcorp.flaccy.server-path", qos: .utility))
        pathMonitor = monitor
    }

    private func refreshLiveChannel() {
        let wanted = ServerSyncEntitlement.shared.isEntitled && ServerSyncService.engine.connectedServer != nil
            && (isActive || PlayOnService.shared.keepsChannelInBackground)
        if wanted, liveChannel != nil, liveChannelOwner != Self.channelOwner() { stopLiveChannel() }
        if wanted { startLiveChannel() } else { stopLiveChannel() }
    }

    /// Which enrollment a live channel speaks for: the server and this device's id on it. A channel opened before the person
    /// connected again, to another server or as a new device on the same one, would otherwise go on speaking for the old one.
    private static func channelOwner() -> String? {
        ServerSyncService.engine.connectedServer.map { "\($0.url.absoluteString)|\($0.deviceID)" }
    }

    private func startLiveChannel() {
        guard liveChannel == nil, let server = ServerSyncService.engine.connectedServer else { return }
        let channel = FlaccyServerLiveChannel(
            baseURL: server.url,
            trust: server.trust,
            token: { ServerSyncService.deviceToken(for: server.url) },
            onPoke: { Task { await ServerSyncService.engine.serverPoked() } },
            onEvent: PlayOnService.shared.channelEvents()
        )
        liveChannel = channel
        liveChannelOwner = Self.channelOwner()
        PlayOnService.shared.attach(channel)
        Task { await channel.start() }
    }

    private func stopLiveChannel() {
        guard let channel = liveChannel else { return }
        liveChannel = nil
        liveChannelOwner = nil
        PlayOnService.shared.detach()
        Task { await channel.stop() }
    }

    /// Everything that shows a cover another device chose or took away asks for it again.
    private func repaintCovers(_ changes: ServerSyncChanges) {
        let playlists = changes.playlistCovers.map { (title: PlaylistCover.title(forPlaylist: $0), artist: PlaylistCover.artist) }
        let keys = changes.albumCovers.map { (title: $0.title, artist: $0.artist) } + playlists
        guard !keys.isEmpty else { return }
        MidgarLog.info("A sync brought covers for \(changes.albumCovers.count) album names and \(playlists.count) playlists", category: .sync)
        AlbumArtworkCache.shared.invalidate(keys: keys)
    }

    private func deliver(_ changes: ServerSyncChanges) {
        MidgarLog.info(
            "A sync brought changes: playlists \(changes.playlists), loves \(changes.loves), song volumes \(changes.songGains), album volumes \(changes.albumGains), hidden songs \(changes.hiddenSongs), playheads \(changes.playheads), plays \(changes.listens)",
            category: .sync
        )
        if changes.loves { LovedTracksService.shared.reloadFromDatabase() }
        if changes.songGains { SongVolumeStore.shared.reload() }
        if changes.albumGains { AlbumVolumeStore.shared.reload() }
        if changes.songTimes { SongTimesStore.shared.reload() }
        if changes.hiddenSongs { Task { await Library.shared.reloadFromDatabase() } }
        if !changes.editedTrackIDs.isEmpty || changes.albumDetails {
            MidgarLog.info(
                "A sync brought Get Info edits on \(changes.editedTrackIDs.count) songs, album details \(changes.albumDetails)",
                category: .sync
            )
            let edited = changes.editedTrackIDs
            let albums = changes.albumDetails
            Task { await TrackInfoService.adoptSynced(trackIDs: edited, albumDetails: albums) }
        }
        repaintCovers(changes)
        if changes.smartPlaylists {
            MidgarLog.info("A sync brought smart playlist changes", category: .sync)
            NotificationCenter.default.post(name: SmartPlaylistLibrary.didChange, object: nil)
        }
        if changes.listens > 0 { NotificationCenter.default.post(name: ListenHistorySync.didChange, object: nil) }
        if changes.playlists || changes.lyricsOffsets || changes.listens > 0 {
            NotificationCenter.default.post(name: Self.changesDidArrive, object: nil)
        }
    }
}
