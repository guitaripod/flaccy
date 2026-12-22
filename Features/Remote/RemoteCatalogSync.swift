import FlaccyCore
import FlaccyEngine
import Foundation

/// What one catalog sync did to a server's rows.
nonisolated struct RemoteSyncReport: Sendable, Equatable {
    var songs = 0
    var inserted = 0
    var updated = 0
    var newVersions = 0
    var removed = 0
}

/// Keeps the library rows of each server in step with the server's catalog: reads every song,
/// compares it with the rows by the shared `RemoteCatalogDiff`, applies the difference in one
/// transaction, fetches the album covers the library lacks, and tells every screen.
actor RemoteCatalogSync {

    static let shared = RemoteCatalogSync()

    static let staleAfter: TimeInterval = 6 * 3_600
    static let changeProbeGap: TimeInterval = 30
    private static let markersKey = "remoteCatalogMarkers"
    private static let creditRepairKey = "remoteCreditRepair.v2"
    static let pageSize = 500
    static let albumParallelism = 4
    static let coverSize = 600

    /// A cover to ask the server for by `coverArt` and to keep under the album's title and artist.
    typealias WantedCover = (title: String, artist: String, coverArt: String)

    private var running: [String: Task<RemoteSyncReport, Error>] = [:]
    /// Per running sync, the songs the library already lists: those it held when the sync began and those a page has shown since.
    private var listed: [String: Set<String>] = [:]
    /// Per running sync, how many songs a page showed before the sync's own diff ran.
    private var shownEarly: [String: Int] = [:]

    /// Syncs every server whose last sync is older than six hours, or that never synced, and sends the stars that did not reach their server.
    func syncStaleServers(now: Date = Date()) async {
        let servers = (try? await RemoteServers.shared.list()) ?? []
        for server in servers where Self.isStale(server.lastSyncedAt, now: now) && RemoteLibraryVisibility.isShown(serverID: server.id) {
            _ = try? await sync(serverID: server.id)
        }
        await RemoteServerReports.flushPendingStars()
    }

    /// Asks each shown server with one `getScanStatus` whether its library changed since its last sync, and syncs
    /// those that say so, so music added on a server appears when the app comes to the front instead of at the
    /// six-hourly sync. Asks again only after `changeProbeGap`; a server that does not answer is left alone.
    func syncChangedServers(now: Date = Date()) async {
        if let lastProbe, now.timeIntervalSince(lastProbe) < Self.changeProbeGap { return }
        lastProbe = now
        let servers = (try? await RemoteServers.shared.list()) ?? []
        for server in servers where RemoteLibraryVisibility.isShown(serverID: server.id) && running[server.id] == nil {
            guard let client = try? await RemoteServers.shared.client(for: server.id),
                  let status = try? await client.scanStatus() else { continue }
            let current = RemoteCatalogMarker(status: status)
            guard RemoteCatalogMarker.changed(remembered: Self.marker(serverID: server.id), current: current) else { continue }
            RemoteLog.info("Library on \(client.host) changed since the last sync; syncing")
            _ = try? await sync(serverID: server.id)
        }
    }

    private var lastProbe: Date?

    nonisolated private static func marker(serverID: String) -> RemoteCatalogMarker? {
        (UserDefaults.standard.dictionary(forKey: markersKey)?[serverID] as? String).flatMap(RemoteCatalogMarker.init(encoded:))
    }

    nonisolated private static func remember(_ marker: RemoteCatalogMarker?, serverID: String) {
        var all = UserDefaults.standard.dictionary(forKey: markersKey) ?? [:]
        all[serverID] = marker?.encoded
        UserDefaults.standard.set(all, forKey: markersKey)
    }

    /// Drops what the last sync of a removed server remembered about its library.
    nonisolated static func forgetMarker(serverID: String) {
        remember(nil, serverID: serverID)
    }

    static func isStale(_ lastSyncedAt: Date?, now: Date) -> Bool {
        guard let lastSyncedAt else { return true }
        return now.timeIntervalSince(lastSyncedAt) > staleAfter
    }

    /// Syncs one server. A sync already running for it is joined rather than started twice.
    @discardableResult
    func sync(serverID: String) async throws -> RemoteSyncReport {
        guard RemoteLibraryVisibility.isShown(serverID: serverID) else { return RemoteSyncReport() }
        if let existing = running[serverID] { return try await existing.value }
        let task = Task { try await self.performSync(serverID: serverID) }
        running[serverID] = task
        defer { running[serverID] = nil }
        return try await task.value
    }

    /// Posted on the main queue when a server's songs reached the library for the first time, with the server id as the object.
    static let firstSyncDidFinish = Notification.Name("RemoteCatalogSyncFirstSyncDidFinish")

    @MainActor
    private static func announceFirstSync(serverID: String) {
        NotificationCenter.default.post(name: firstSyncDidFinish, object: serverID)
    }

    func cancel(serverID: String) {
        running[serverID]?.cancel()
        running[serverID] = nil
    }

    /// Announces songs that left the library with their server, as a local reload announces deleted files.
    func publishRemoval(paths: [String]) async {
        let urls = Set(paths.compactMap { RemoteTrackPath(path: $0)?.assetURL })
        await MainActor.run {
            if !urls.isEmpty { AudioPlayer.shared.handleDeletedTracks(urls) }
        }
        await publishLibraryChange()
    }

    /// Records that the server serves new bytes under a song's name, found while streaming it.
    func noteNewVersion(path: String, size: Int64?) async {
        guard (try? DatabaseManager.shared.bumpRemoteRevision(path: path, size: size, now: Date())) == true else { return }
        RemoteSongDirectory.shared.invalidate(paths: [path])
        await publishLibraryChange()
        await announceRevisions([path])
    }

    private func performSync(serverID: String) async throws -> RemoteSyncReport {
        let record = try? DatabaseManager.shared.fetchRemoteServer(id: serverID)
        let isFirstSync = record?.lastSyncedAt == nil
        RemoteSyncStatus.shared.begin(serverID: serverID, name: record?.name ?? serverID, isFirstSync: isFirstSync)
        do {
            let report = try await runSync(serverID: serverID)
            await ServerSyncService.engine.resolveGhosts()
            RemoteAvailability.shared.setReachable(serverID: serverID, true)
            RemoteSyncStatus.shared.finish(serverID: serverID, failure: nil)
            if isFirstSync { await Self.announceFirstSync(serverID: serverID) }
            return report
        } catch is CancellationError {
            RemoteSyncStatus.shared.finish(serverID: serverID, failure: nil)
            throw CancellationError()
        } catch {
            let host = await RemoteServers.shared.displayHost(for: serverID)
            let failure = RemoteFailure.from(error, host: host)
            switch failure {
            case .unreachable, .tlsFailure: RemoteAvailability.shared.setReachable(serverID: serverID, false)
            default: break
            }
            RemoteSyncStatus.shared.finish(serverID: serverID, failure: failure.errorDescription)
            RemoteLog.error("Sync of \(host) failed: \(failure.errorDescription ?? "unknown")")
            throw failure
        }
    }

    private func runSync(serverID: String) async throws -> RemoteSyncReport {
        let client = try await RemoteServers.shared.client(for: serverID)
        let database = DatabaseManager.shared
        let started = Date()
        Task { if let total = await client.songTotal() { RemoteSyncStatus.shared.update(serverID: serverID, songTotal: total) } }
        listed[serverID] = Set(try database.fetchRemoteCatalogItems(serverID: serverID).map(\.id))
        shownEarly[serverID] = 0
        defer {
            listed[serverID] = nil
            shownEarly[serverID] = nil
        }
        let marker = (try? await client.scanStatus()).map(RemoteCatalogMarker.init(status:))
        let songs = try await fetchAllSongs(client, serverID: serverID, now: started)
        try Task.checkCancellation()
        let server = songs.map(Self.item(from:))
        let local = try database.fetchRemoteCatalogItems(serverID: serverID)
        let diff = RemoteCatalogDiff.diff(server: server, local: local)
        let repairingCredits = !Self.creditsRepaired(serverID: serverID)
        let updated = repairingCredits ? Self.keptSongs(local: local, diff: diff) : diff.updated
        let byID = Dictionary(songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func entries(_ ids: [String]) -> [(songID: String, facts: RemoteSongFacts)] {
            ids.compactMap { id in byID[id].map { (songID: id, facts: Self.facts(from: $0)) } }
        }
        let change = RemoteCatalogChange(
            serverID: serverID,
            inserts: entries(diff.inserted),
            updates: entries(updated),
            newVersions: entries(diff.newVersions),
            removedSongIDs: diff.removed,
            playStates: Self.playStates(of: songs, serverID: serverID),
            now: started
        )
        try database.applyRemoteCatalog(change)
        await adoptLoudness(of: songs, serverID: serverID)
        adoptAlbumDetails(of: songs, serverID: serverID)
        let touched = (updated + diff.newVersions + diff.removed).map { RemoteTrackPath(serverID: serverID, songID: $0).path }
        RemoteSongDirectory.shared.invalidate(paths: touched)
        let dropped = diff.newVersions.map { RemoteTrackPath(serverID: serverID, songID: $0) }
        let removedSongs = diff.removed.map { RemoteTrackPath(serverID: serverID, songID: $0) }
        await RemoteStreamCache.shared.discardFiles(of: removedSongs)
        RemoteAvailability.shared.forget(paths: removedSongs.map(\.path))
        await RemoteStreamCache.shared.replaceFilesOfNewVersions(dropped)
        try database.markRemoteServerSynced(id: serverID, at: Date())
        Self.remember(marker, serverID: serverID)
        if let record = try? database.fetchRemoteServer(id: serverID), record.isFlaccyServer {
            await noteLookups(client: client, record: record)
        }
        let coversAdded = await fetchMissingCovers(client: client, songs: songs.map(Self.facts(from:)))
        let refiled = repairingCredits ? Set(byID.keys) : Self.songsOnAnotherAlbum(server: server, local: local)
        let coversReplaced = await fetchCreditedCovers(
            client: client, songs: songs.filter { refiled.contains($0.id) }.map(Self.facts(from:))
        )
        if repairingCredits { Self.markCreditsRepaired(serverID: serverID) }
        await publishLibraryChange(covers: coversAdded + coversReplaced)
        if !diff.newVersions.isEmpty {
            await announceRevisions(diff.newVersions.map { RemoteTrackPath(serverID: serverID, songID: $0).path })
        }
        let report = RemoteSyncReport(
            songs: songs.count,
            inserted: diff.inserted.count + (shownEarly[serverID] ?? 0),
            updated: updated.count,
            newVersions: diff.newVersions.count,
            removed: diff.removed.count
        )
        RemoteLog.info("Synced \(client.host): \(report.songs) songs, \(report.inserted) new, \(report.updated) changed, \(report.newVersions) new versions, \(report.removed) removed")
        return report
    }

    /// Whether this server's rows have had the one full metadata refresh that undoes the old credit
    /// pass. Before it clustered a server's songs by their server album, the Apple pass took the
    /// `remote://<server>` folder for one release and wrote a single majority album artist over every
    /// release on the server sharing an album title, and the catalog diff never compares album
    /// artist, so only a refresh of every row puts each song's own tag back for the pass to resolve.
    /// The second round (v2) picks up the albums a server regrouped while the diff did not compare
    /// the server's album either, with their covers.
    private static func creditsRepaired(serverID: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: creditRepairKey) ?? []).contains(serverID)
    }

    private static func markCreditsRepaired(serverID: String) {
        var repaired = UserDefaults.standard.stringArray(forKey: creditRepairKey) ?? []
        guard !repaired.contains(serverID) else { return }
        repaired.append(serverID)
        UserDefaults.standard.set(repaired, forKey: creditRepairKey)
    }

    /// The songs the library already lists that stay on the server without a new version, whose
    /// metadata a credit repair rewrites from the server; new versions rewrite theirs anyway.
    private static func keptSongs(local: [RemoteCatalogDiff.Item], diff: RemoteCatalogDiff.Result) -> [String] {
        let skipped = Set(diff.removed).union(diff.newVersions)
        return local.map(\.id).filter { !skipped.contains($0) }
    }

    /// Every song of the server through `search3` pages; a server that answers an empty query with nothing is read album by album.
    /// The songs of each page that the library does not list yet are shown before the next page is asked for, so a first sync of a
    /// large library fills the screens as it reads instead of leaving them empty until the last page.
    private func fetchAllSongs(_ client: SubsonicClient, serverID: String, now: Date) async throws -> [SubsonicResponse.Child] {
        var songs: [SubsonicResponse.Child] = []
        var seen = Set<String>()
        var offset = 0
        var previousFirst: String?
        while true {
            try Task.checkCancellation()
            let page = try await client.songsPage(offset: offset, size: Self.pageSize)
            guard let first = page.first, first.id != previousFirst else { break }
            previousFirst = first.id
            let fresh = page.filter { seen.insert($0.id).inserted }
            songs.append(contentsOf: fresh)
            offset += page.count
            RemoteSyncStatus.shared.update(serverID: client.serverID, songsRead: songs.count)
            try await show(fresh, serverID: serverID, now: now)
        }
        if songs.isEmpty { return try await fetchSongsAlbumByAlbum(client, serverID: serverID, now: now) }
        return songs
    }

    private func fetchSongsAlbumByAlbum(_ client: SubsonicClient, serverID: String, now: Date) async throws -> [SubsonicResponse.Child] {
        var albumIDs: [String] = []
        var offset = 0
        var previousFirst: String?
        while true {
            try Task.checkCancellation()
            let page = try await client.albumsPage(offset: offset, size: Self.pageSize)
            guard let first = page.first, first.id != previousFirst else { break }
            previousFirst = first.id
            albumIDs.append(contentsOf: page.map(\.id))
            offset += page.count
        }
        var songs: [SubsonicResponse.Child] = []
        var seen = Set<String>()
        try await withThrowingTaskGroup(of: [SubsonicResponse.Child].self) { group in
            var pending = albumIDs.makeIterator()
            func addNext(_ group: inout ThrowingTaskGroup<[SubsonicResponse.Child], Error>) -> Bool {
                guard let id = pending.next() else { return false }
                group.addTask { try await client.album(id: id).song ?? [] }
                return true
            }
            for _ in 0..<Self.albumParallelism { _ = addNext(&group) }
            for try await batch in group {
                let fresh = batch.filter { seen.insert($0.id).inserted }
                songs.append(contentsOf: fresh)
                RemoteSyncStatus.shared.update(serverID: client.serverID, songsRead: songs.count)
                try await show(fresh, serverID: serverID, now: now)
                _ = addNext(&group)
            }
        }
        return songs
    }

    /// Adds a page's songs that the library does not list yet and reloads the screens. Songs it already lists wait for the sync's
    /// own diff, which also applies every change and removal once the whole catalog is read.
    private func show(_ songs: [SubsonicResponse.Child], serverID: String, now: Date) async throws {
        guard var known = listed[serverID] else { return }
        let unseen = songs.filter { known.insert($0.id).inserted }
        listed[serverID] = known
        guard !unseen.isEmpty else { return }
        let change = RemoteCatalogChange(
            serverID: serverID,
            inserts: unseen.map { (songID: $0.id, facts: Self.facts(from: $0)) },
            updates: [],
            newVersions: [],
            removedSongIDs: [],
            playStates: Self.playStates(of: unseen, serverID: serverID),
            now: now
        )
        try DatabaseManager.shared.applyRemoteCatalog(change)
        shownEarly[serverID, default: 0] += unseen.count
        await publishLibraryChange()
    }

    /// Files the loudness the server measured for its songs, so Sound Check plays a streamed song at its level
    /// from the first second instead of waiting for a whole cached copy to measure here.
    private func adoptLoudness(of songs: [SubsonicResponse.Child], serverID: String) async {
        let measured = Self.serverLoudness(of: songs, serverID: serverID)
        guard !measured.isEmpty else { return }
        do {
            let adopted = try DatabaseManager.shared.adoptServerSoundChecks(measured)
            guard !adopted.isEmpty else { return }
            RemoteLog.info("Took the loudness of \(adopted.count) songs from the server for Sound Check")
            await SoundCheckStore.shared.absorb(adopted)
        } catch {
            RemoteLog.error("Could not keep the server's loudness: \(error.localizedDescription)")
        }
    }

    /// Fills in each album's year and genre from what the server says about its songs, where the library has none.
    private func adoptAlbumDetails(of songs: [SubsonicResponse.Child], serverID: String) {
        do {
            let changed = try DatabaseManager.shared.adoptServerAlbumDetails(Self.albumDetails(of: songs, serverID: serverID))
            if changed > 0 { RemoteLog.info("Took the year or genre of \(changed) albums from the server") }
        } catch {
            RemoteLog.error("Could not keep the server's album details: \(error.localizedDescription)")
        }
    }

    /// One song of each album the server gives a year or genre for, as its stored path with the two values.
    /// Mirrors `album_details` in `linux/library/src/remote/sync.rs`.
    nonisolated static func albumDetails(of songs: [SubsonicResponse.Child], serverID: String) -> [(path: String, year: String?, genre: String?)] {
        var seen = Set<String>()
        return songs.compactMap { song in
            let year = song.year.flatMap { $0 > 0 ? String($0) : nil }
            let trimmed = song.genre?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let genre: String? = trimmed.isEmpty ? nil : trimmed
            guard year != nil || genre != nil, seen.insert(song.albumId ?? song.album ?? "").inserted else { return nil }
            return (RemoteTrackPath(serverID: serverID, songID: song.id).path, year, genre)
        }
    }

    /// Asks a Flaccy Server whether it looks up covers, details and lyrics itself and records the answer, so this
    /// device leaves those to it. An unanswered question keeps what was recorded last.
    private func noteLookups(client: SubsonicClient, record: RemoteServerRecord) async {
        guard let features = try? await client.flaccyFeatures() else { return }
        let looksUp = features.contains(FlaccyServerHello.lookups)
        guard looksUp != record.looksUp else { return }
        do {
            try DatabaseManager.shared.setRemoteServerLooksUp(id: record.id, looksUp: looksUp)
            RemoteLog.info("\(client.host) \(looksUp ? "looks up" : "no longer looks up") covers, details and lyrics for its songs")
        } catch {
            RemoteLog.error("Could not record whether \(client.host) looks things up: \(error.localizedDescription)")
        }
    }

    /// Fetches the cover of every album the library has no cover for, once per album, a few at a time.
    private func fetchMissingCovers(client: SubsonicClient, songs: [RemoteSongFacts]) async -> [(title: String, artist: String)] {
        let database = DatabaseManager.shared
        var wanted: [String: WantedCover] = [:]
        for song in songs {
            guard let coverArt = song.coverArt, !song.albumTitle.isEmpty else { continue }
            let key = song.albumTitle + "\u{0}" + song.artist
            guard wanted[key] == nil else { continue }
            let hasCover = (try? database.fetchAlbumInfoStatus(title: song.albumTitle, artist: song.artist).hasCover) ?? false
            if !hasCover { wanted[key] = (song.albumTitle, song.artist, coverArt) }
        }
        return await fetchCovers(Array(wanted.values), client: client) { album, data in
            try database.saveAlbumCoverArtIfMissing(title: album.title, artist: album.artist, data: data)
        }
    }

    /// Gives each release filed under a credit its performers do not carry the cover its server shows for it. Such a
    /// release otherwise adopts a cover from its performers, and theirs can date from when the server listed each of
    /// them as an album of its own.
    private func fetchCreditedCovers(client: SubsonicClient, songs: [RemoteSongFacts]) async -> [(title: String, artist: String)] {
        let database = DatabaseManager.shared
        return await fetchCovers(Self.creditedCovers(of: songs), client: client) { album, data in
            try database.replaceAlbumCoverArt(title: album.title, artist: album.artist, data: data)
        }
    }

    nonisolated static func creditedCovers(of songs: [RemoteSongFacts]) -> [WantedCover] {
        var seen = Set<String>()
        return songs.compactMap { song in
            guard let coverArt = song.coverArt, let credit = song.albumArtist, credit != song.artist, !song.albumTitle.isEmpty,
                  seen.insert(song.albumTitle + "\u{0}" + credit).inserted
            else { return nil }
            return (song.albumTitle, credit, coverArt)
        }
    }

    /// The songs the server lists on another album than their rows do.
    nonisolated static func songsOnAnotherAlbum(server: [RemoteCatalogDiff.Item], local: [RemoteCatalogDiff.Item]) -> Set<String> {
        let known = Dictionary(local.map { ($0.id, $0.albumID) }, uniquingKeysWith: { first, _ in first })
        return Set(server.filter { song in known[song.id].map { $0 != song.albumID } ?? false }.map(\.id))
    }

    /// Downloads `wanted` a few at a time and hands each to `store`; returns those it stored.
    private func fetchCovers(
        _ wanted: [WantedCover], client: SubsonicClient, store: @escaping @Sendable (WantedCover, Data) throws -> Void
    ) async -> [(title: String, artist: String)] {
        var added: [(title: String, artist: String)] = []
        await withTaskGroup(of: (title: String, artist: String)?.self) { group in
            var pending = wanted.makeIterator()
            func addNext(_ group: inout TaskGroup<(title: String, artist: String)?>) -> Bool {
                guard let album = pending.next() else { return false }
                group.addTask {
                    guard let data = try? await client.coverArt(id: album.coverArt, size: Self.coverSize) else { return nil }
                    do {
                        try store(album, data)
                        return (album.title, album.artist)
                    } catch {
                        RemoteLog.error("Could not store a cover: \(error.localizedDescription)")
                        return nil
                    }
                }
                return true
            }
            for _ in 0..<Self.albumParallelism { _ = addNext(&group) }
            for await result in group {
                if let result { added.append(result) }
                _ = addNext(&group)
            }
        }
        return added
    }

    private func publishLibraryChange(covers: [(title: String, artist: String)] = []) async {
        await MainActor.run {
            if !covers.isEmpty { AlbumArtworkCache.shared.invalidate(keys: covers) }
            LovedTracksService.shared.reloadFromDatabase()
        }
        await Self.reloadLibrary()
    }

    @MainActor
    private static func reloadLibrary() async {
        await Library.shared.reloadFromDatabase()
    }

    private func announceRevisions(_ paths: [String]) async {
        await MainActor.run {
            NotificationCenter.default.post(
                name: Library.tracksRevised,
                object: nil,
                userInfo: [Library.RevisionKey.paths: paths]
            )
        }
    }
}

extension RemoteCatalogSync {

    nonisolated static func item(from child: SubsonicResponse.Child) -> RemoteCatalogDiff.Item {
        let facts = facts(from: child)
        return RemoteCatalogDiff.Item(
            id: child.id,
            size: facts.size,
            duration: facts.duration,
            title: facts.title,
            artist: facts.artist,
            album: facts.albumTitle,
            track: facts.trackNumber,
            disc: facts.discNumber,
            albumID: facts.albumId,
            fingerprint: facts.fingerprint
        )
    }

    nonisolated static func facts(from child: SubsonicResponse.Child) -> RemoteSongFacts {
        RemoteSongFacts(
            title: child.title,
            artist: nonEmpty(child.artist) ?? nonEmpty(child.displayArtist) ?? "Unknown Artist",
            albumTitle: nonEmpty(child.album) ?? "Unknown Album",
            albumArtist: nonEmpty(child.displayAlbumArtist),
            trackNumber: child.track ?? 0,
            discNumber: child.discNumber,
            duration: duration(of: child),
            suffix: nonEmpty(child.suffix)?.lowercased(),
            size: child.size,
            coverArt: nonEmpty(child.coverArt),
            albumId: nonEmpty(child.albumId),
            codec: codec(suffix: child.suffix, bitDepth: child.bitDepth),
            bitDepth: positive(child.bitDepth),
            sampleRate: positive(child.samplingRate),
            channels: positive(child.channelCount),
            fingerprint: nonEmpty(child.flaccyFingerprint),
            created: child.created.flatMap(parseDate)
        )
    }

    /// A server song's duration, falling back to the size and bitrate it reports
    /// when the server omits `duration`, so remote rows keep a scrubbable length.
    nonisolated static func duration(of child: SubsonicResponse.Child) -> Double {
        if let duration = child.duration, duration.isFinite, duration > 0 { return duration }
        guard let size = child.size, size > 0, let bitRate = child.bitRate, bitRate > 0 else { return 0 }
        return Double(size) * 8.0 / (Double(bitRate) * 1000.0)
    }

    /// The Sound Check measurement of every song whose server reports a track gain, keyed the way the Sound Check
    /// store files a server song.
    nonisolated static func serverLoudness(of songs: [SubsonicResponse.Child], serverID: String) -> [String: SoundCheckMeasurement] {
        var measured: [String: SoundCheckMeasurement] = [:]
        for child in songs {
            guard let gain = child.replayGain, let lufs = gain.trackLUFS, lufs.isFinite else { continue }
            let key = RemoteTrackPath(serverID: serverID, songID: child.id).assetURL.absoluteString
            measured[key] = .fromServer(sizeBytes: child.size ?? 0, lufs: lufs, peak: min(max(gain.trackPeak ?? 1, 0), 4))
        }
        return measured
    }

    nonisolated static func playState(of child: SubsonicResponse.Child, starWish: Bool? = nil) -> RemoteSongPlayState {
        RemoteSongPlayState(
            songID: child.id,
            starred: starWish ?? (child.starred != nil),
            playCount: child.playCount,
            played: child.played.flatMap(parseDate)
        )
    }

    /// The play state of each song as the server reports it, except a love or unlove made here that has not
    /// reached the server yet, which the catalog must not undo.
    nonisolated static func playStates(of songs: [SubsonicResponse.Child], serverID: String) -> [RemoteSongPlayState] {
        let wishes = RemoteServerReports.pending()
        return songs.map { child in
            playState(of: child, starWish: wishes[RemoteTrackPath(serverID: serverID, songID: child.id).path])
        }
    }

    /// The codec names the library's own files carry, derived from the suffix; a `.m4a` with a bit depth is lossless.
    nonisolated static func codec(suffix: String?, bitDepth: Int?) -> String? {
        switch (suffix ?? "").lowercased() {
        case "": nil
        case "m4a", "mp4": (bitDepth ?? 0) > 0 ? "ALAC" : "AAC"
        case "aif", "aiff": "AIFF"
        case "wave": "WAV"
        case let other: other.uppercased()
        }
    }

    nonisolated static func parseDate(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }

    nonisolated private static func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        return text
    }

    nonisolated private static func positive(_ value: Int?) -> Int? {
        guard let value, value > 0 else { return nil }
        return value
    }
}
