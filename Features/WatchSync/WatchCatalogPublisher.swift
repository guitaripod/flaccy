import FlaccyCore
import FlaccyEngine
import Foundation
import GRDB
import MidgarCore
import UIKit
import WatchConnectivity

/// Keeps the watch's `WatchCatalog` in step with the phone: the details, playing levels and playlists of the songs
/// the person sends to the watch. It is worked out again a few seconds after anything it depends on changes, and sent
/// as one file only when it differs from the catalog the watch reports holding in its heartbeat, so a watch that lost
/// its copy gets a new one and an unchanged catalog never costs the radio.
@MainActor
final class WatchCatalogPublisher {

    static let shared = WatchCatalogPublisher()

    private static let settleDelay: Duration = .seconds(3)
    private static let handOffGrace: TimeInterval = 120
    private static let retryDelay: Duration = .seconds(60)

    private var observers: [NSObjectProtocol] = []
    private var playlistsToken: AnyDatabaseCancellable?
    private var smartToken: AnyDatabaseCancellable?
    private var rebuildTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var lastRequested: Set<String> = []
    private var current: (data: Data, digest: String)?
    private var watchDigest: String?
    private var inFlight: (digest: String, transfer: WCSessionFileTransfer)?
    private var handedOff: (digest: String, at: Date)?

    private init() {}

    private static var directory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WatchCatalog", isDirectory: true)
    }

    /// Starts following everything the catalog is made of. Called once when the watch session starts. Plays and
    /// loves reach smart playlists, so a song change and the app leaving the screen also look again; an unchanged
    /// catalog is never sent.
    func start() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            Library.didUpdateNotification,
            SoundCheckStore.didChange,
            SongVolumeStore.didChange,
            SongTimesStore.didChange,
            SmartPlaylistLibrary.didChange,
            PlaylistWriter.didChange,
            AudioPlayer.trackDidChange,
            UIApplication.didEnterBackgroundNotification,
        ]
        for name in names {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { WatchCatalogPublisher.shared.scheduleRebuild() }
            })
        }
        observers.append(center.addObserver(forName: WatchSyncService.stateDidChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { WatchCatalogPublisher.shared.requestedMayHaveChanged() }
        })
        playlistsToken = DatabaseManager.shared.observePlaylists { _ in WatchCatalogPublisher.shared.scheduleRebuild() }
        smartToken = DatabaseManager.shared.observeSmartPlaylists { _ in WatchCatalogPublisher.shared.scheduleRebuild() }
        scheduleRebuild()
    }

    /// The service announces every step of a run; only a change to the songs the person sends makes a new catalog.
    private func requestedMayHaveChanged() {
        let requested = WatchSyncService.shared.ledger.requested
        guard requested != lastRequested else { return }
        lastRequested = requested
        scheduleRebuild()
    }

    /// What the watch's heartbeat says it holds; a heartbeat from a watch build that predates the catalog says nothing.
    func watchReported(digest: String?) {
        guard let digest, digest != watchDigest else { return }
        watchDigest = digest
        sendIfNeeded()
    }

    /// Forgets what was sent, for a watch whose app was removed: its next catalog goes out in full.
    func forgetWatch() {
        watchDigest = nil
        handedOff = nil
        inFlight = nil
    }

    /// Whether `transfer` carries a catalog, so song bookkeeping leaves it alone.
    nonisolated static func carriesCatalog(_ transfer: WCSessionFileTransfer) -> Bool {
        WatchCatalogTransfer.isCatalog(transfer.file.metadata)
    }

    /// The end of a catalog's file transfer: a delivered one is remembered, a failed one is tried again later.
    func transferFinished(_ transfer: WCSessionFileTransfer, failure: String?) {
        try? FileManager.default.removeItem(at: transfer.file.fileURL)
        guard let inFlight, inFlight.transfer === transfer else { return }
        self.inFlight = nil
        if let failure {
            MidgarLog.notice("Watch catalog transfer failed: \(failure)", category: .connectivity)
            retryTask?.cancel()
            retryTask = Task {
                try? await Task.sleep(for: Self.retryDelay)
                guard !Task.isCancelled else { return }
                self.sendIfNeeded()
            }
            return
        }
        handedOff = (inFlight.digest, Date())
        MidgarLog.info("Watch catalog \(inFlight.digest) handed to the watch", category: .connectivity)
    }

    /// Works the catalog out a few seconds from now; changes that arrive meanwhile ride along with it.
    func scheduleRebuild() {
        guard rebuildTask == nil else { return }
        rebuildTask = Task {
            try? await Task.sleep(for: Self.settleDelay)
            self.rebuildTask = nil
            await self.rebuild()
        }
    }

    private func rebuild() async {
        let service = WatchSyncService.shared
        guard service.isActivated, service.isWatchAppInstalled else { return }
        let inputs = Self.inputs(service: service)
        let catalog = await Task.detached(priority: .utility) { Self.catalog(from: inputs) }.value
        let data = catalog.encoded()
        current = (data, WatchCatalog.digest(of: data))
        sendIfNeeded()
    }

    private func sendIfNeeded() {
        guard let current, current.digest != watchDigest, inFlight?.digest != current.digest else { return }
        if let handedOff, handedOff.digest == current.digest, Date().timeIntervalSince(handedOff.at) < Self.handOffGrace { return }
        guard let session = WatchSyncService.shared.wcSession, session.activationState == .activated, session.isWatchAppInstalled else { return }
        do {
            try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
            let url = Self.directory.appendingPathComponent("\(current.digest).json")
            try current.data.write(to: url, options: .atomic)
            inFlight?.transfer.cancel()
            for transfer in session.outstandingFileTransfers where Self.carriesCatalog(transfer) { transfer.cancel() }
            inFlight = (current.digest, session.transferFile(url, metadata: WatchCatalogTransfer.metadata))
            MidgarLog.info("Sending watch catalog \(current.digest) (\(current.data.count) bytes)", category: .connectivity)
        } catch {
            MidgarLog.error("Watch catalog could not be written: \(error.localizedDescription)", category: .connectivity)
        }
    }

    /// What the catalog is made of, read on the main actor where the library and the level stores live.
    private struct Inputs: Sendable {
        var details: [String: WatchCatalog.Details] = [:]
        var levels: [String: Int] = [:]
        var times: [String: SongTimes] = [:]
        var stemsByPath: [String: String] = [:]
    }

    private static func inputs(service: WatchSyncService) -> Inputs {
        var inputs = Inputs()
        let genres = albumGenres()
        for stem in service.ledger.requested {
            guard let track = service.track(forStem: stem) else { continue }
            inputs.details[stem] = WatchCatalog.Details(
                title: track.title,
                artist: track.artist,
                album: track.albumTitle,
                albumArtist: track.albumArtist,
                trackNumber: track.trackNumber,
                genre: genres[track.fileURL]
            )
            let level = SoundCheck.combined(
                songGain: SongVolumeStore.shared.level(for: track),
                albumGain: AlbumVolumeStore.shared.level(for: track),
                soundCheck: SoundCheckStore.shared.tenths(for: track)
            )
            if level != 0 { inputs.levels[stem] = level }
            let times = SongTimesStore.shared.times(for: track)
            if !times.isEmpty { inputs.times[stem] = times }
            inputs.stemsByPath[LibraryPaths.relativePath(of: track.fileURL)] = stem
        }
        return inputs
    }

    /// Each song's album genre as its album page shows it, by file.
    private static func albumGenres() -> [URL: String] {
        var genres: [URL: String] = [:]
        for album in Library.shared.albums {
            guard let genre = album.genre, !genre.isEmpty else { continue }
            for track in album.tracks { genres[track.fileURL] = genre }
        }
        return genres
    }

    /// The catalog for `inputs`: playlists, then smart playlists as the phone lists them, each narrowed to the songs
    /// sent to the watch.
    nonisolated private static func catalog(from inputs: Inputs) -> WatchCatalog {
        guard !inputs.details.isEmpty else { return .empty }
        let database = DatabaseManager.shared
        var playlists: [WatchCatalog.Playlist] = []
        for record in (try? database.fetchAllPlaylists()) ?? [] {
            guard let id = record.id else { continue }
            let paths = ((try? database.fetchPlaylistTracks(playlistId: id)) ?? []).map(\.trackFileURL)
            playlists.append(.init(id: "p\(id)", name: record.name, isSmart: false, stems: stems(of: paths, in: inputs)))
        }
        let summaries = (try? database.smartPlaylistSummaries()) ?? [:]
        for record in (try? database.fetchSmartPlaylists()) ?? [] {
            guard let id = record.id, let songs = summaries[id] else { continue }
            playlists.append(.init(id: "s\(id)", name: record.name, isSmart: true, stems: stems(of: songs.fileURLs, in: inputs)))
        }
        return WatchCatalog(details: inputs.details, levels: inputs.levels, playlists: playlists, times: inputs.times)
    }

    /// The stems of the songs at `paths` that are sent to the watch, each once, in order.
    nonisolated private static func stems(of paths: [String], in inputs: Inputs) -> [String] {
        var seen = Set<String>()
        return paths.compactMap { inputs.stemsByPath[$0] }.filter { seen.insert($0).inserted }
    }
}

/// Carries a finished file transfer to the main actor; WatchConnectivity hands it over on its own queue and only reads
/// it afterwards.
nonisolated struct WatchFileTransferBox: @unchecked Sendable {
    let transfer: WCSessionFileTransfer

    init(_ transfer: WCSessionFileTransfer) {
        self.transfer = transfer
    }
}
