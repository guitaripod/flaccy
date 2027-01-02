import FlaccyCore
import Foundation
import GRDB

/// Writes the visible state of each dirty entity (its base with the live pending mutations folded over it) into the app tables.
enum SyncMaterializer {

    static let lyricsPrefix = "lyr/"
    static let songGainPrefix = "gain/"
    private static let matchingVersion = 4

    static func caller(_ db: Database) throws -> CoreCaller? {
        try SyncMeta.link(db).map { CoreCaller(user: $0.user, role: .member, device: $0.device) }
    }

    static func refresh(_ db: Database, dirty: SyncDirty, caller: CoreCaller) throws -> MaterializeOutcome {
        var outcome = MaterializeOutcome()
        guard !dirty.isEmpty else { return outcome }
        let index = SyncPendingLookup(db)
        let resolver = SyncSongResolver(db: db)
        for id in dirty.playlists.sorted() {
            let base = try SyncBase.doc(db, playlistID: id)
            let key = SyncPending.playlistKey(id)
            let visible = try index.hasPending(for: key)
                ? try ServerCoreBridge.rebasePlaylist(id: id, base: base, caller: caller, pending: index.pending(for: key))
                : base
            try syncPlaylist(db, id: id, visible: visible, resolver: resolver, outcome: &outcome)
        }
        for songKey in dirty.loves.sorted() {
            let base = try SyncBase.love(db, songKey: songKey)
            let key = SyncPending.loveKey(songKey)
            let visible = try index.hasPending(for: key)
                ? try ServerCoreBridge.rebaseLove(songKey: songKey, base: base, caller: caller, pending: index.pending(for: key))
                : base
            if let visible, try setLoved(db, songKey: songKey, loved: visible.loved) {
                outcome.changes.loves = true
            }
        }
        let sourceKeys = SourceSongKeyIndex()
        let now = Date()
        for key in dirty.scalars.sorted() {
            let base = try SyncBase.scalar(db, key: key)
            let pendingKey = SyncPending.scalarKey(key)
            let visible = try index.hasPending(for: pendingKey)
                ? try ServerCoreBridge.rebaseScalar(key: key, base: base, caller: caller, pending: index.pending(for: pendingKey))
                : base
            if key.hasPrefix(songGainPrefix) {
                if let visible, try SongGainTable.write(db, songKey: String(key.dropFirst(songGainPrefix.count)), tenths: try visibleSongGain(visible)) {
                    outcome.changes.songGains = true
                }
                continue
            }
            let value: ServerJSON? = try visible.flatMap { $0.deleted ? nil : try ServerCoreBridge.json($0.value) }
            if key.hasPrefix(PlaylistPlayhead.scalarPrefix) {
                let syncID = String(key.dropFirst(PlaylistPlayhead.scalarPrefix.count))
                if let head = value.flatMap(PlaylistPlayhead.init),
                   try DatabaseManager.applyRemotePlayhead(db, syncID: syncID, head: head) {
                    outcome.changes.playheads = true
                }
                continue
            }
            if key.hasPrefix(SongEditDocument.scalarPrefix) {
                let songKey = String(key.dropFirst(SongEditDocument.scalarPrefix.count))
                let document = value.flatMap(SongEditDocument.init(json:))
                if value != nil, document == nil { continue }
                let changed = try DatabaseManager.applySyncedSongEdit(
                    songKey: songKey, document: document, index: sourceKeys, at: now, in: db
                )
                outcome.changes.editedTrackIDs.formUnion(changed)
                continue
            }
            if key.hasPrefix(AlbumDetailsDocument.scalarPrefix) {
                if let document = value.flatMap(AlbumDetailsDocument.init(json:)), try DatabaseManager.applySyncedAlbumDetails(document, in: db) {
                    outcome.changes.albumDetails = true
                }
                continue
            }
            if key.hasPrefix(AlbumGainDocument.scalarPrefix) {
                let albumKey = String(key.dropFirst(AlbumGainDocument.scalarPrefix.count))
                let document = value.flatMap(AlbumGainDocument.init(json:))
                if visible == nil || (value != nil && document == nil) { continue }
                let changed = try document.map { try AlbumGainTable.write(db, albumKey: albumKey, document: $0) }
                    ?? AlbumGainTable.clear(db, albumKey: albumKey)
                if changed { outcome.changes.albumGains = true }
                continue
            }
            if key.hasPrefix(HiddenSongDocument.scalarPrefix) {
                let songKey = String(key.dropFirst(HiddenSongDocument.scalarPrefix.count))
                let song = value.flatMap(HiddenSongDocument.init(json:))
                if visible == nil || (value != nil && song == nil) { continue }
                let changed = try song.map { try HiddenSongTable.write(db, key: songKey, song: $0) }
                    ?? HiddenSongTable.clear(db, key: songKey)
                if changed { outcome.changes.hiddenSongs = true }
                continue
            }
            if key.hasPrefix(AlbumCoverDocument.scalarPrefix) {
                let cover = try visible.map { AlbumCovers.Visible(deleted: $0.deleted, document: value.flatMap(AlbumCoverDocument.init(json:))) }
                outcome.changes.albumCovers.formUnion(try AlbumCovers.settle(db, key: key, visible: cover))
                continue
            }
            if key.hasPrefix(SongTimes.scalarPrefix) {
                let songKey = String(key.dropFirst(SongTimes.scalarPrefix.count))
                let times = value.map { SongTimes(json: $0) } ?? SongTimes()
                if let times, try SongTimesTable.write(db, songKey: songKey, times: times) {
                    outcome.changes.songTimes = true
                }
                continue
            }
            if key.hasPrefix(SmartPlaylistDocument.scalarPrefix) {
                let syncID = String(key.dropFirst(SmartPlaylistDocument.scalarPrefix.count))
                let document = value.flatMap(SmartPlaylistDocument.init(json:))
                if value != nil, document == nil { continue }
                if try DatabaseManager.applySyncedSmartPlaylist(syncID: syncID, document: document, in: db) {
                    outcome.changes.smartPlaylists = true
                }
                continue
            }
            if let songKey = key.hasPrefix(lyricsPrefix) ? String(key.dropFirst(lyricsPrefix.count)) : nil {
                if let offset = value?.int, try setLyricsOffset(db, songKey: songKey, offsetMs: offset) {
                    outcome.changes.lyricsOffsets = true
                }
            } else {
                outcome.scalars.append(ServerScalarChange(key: key, value: value))
                outcome.changes.scalarKeys.insert(key)
            }
        }
        return outcome
    }

    /// The level a synced song volume asks for. A cleared one is 0; a key with nothing visible, which is what a server too old to
    /// accept `gain/` leaves, never reaches here, so the level set on this device stays.
    private static func visibleSongGain(_ scalar: CoreScalar) throws -> Int {
        guard !scalar.deleted, let tenths = try ServerCoreBridge.json(scalar.value).int else { return 0 }
        return SongGain.fromServer(tenths)
    }

    private static func setLoved(_ db: Database, songKey: String, loved: Bool) throws -> Bool {
        let update = try db.cachedStatement(sql: """
            UPDATE tracks SET loved = ?1 WHERE loved <> ?1
            AND id IN (SELECT trackId FROM sync_song_keys WHERE songKey = ?2)
            """)
        try update.execute(arguments: [loved, songKey])
        return db.changesCount > 0
    }

    private static func setLyricsOffset(_ db: Database, songKey: String, offsetMs: Int64) throws -> Bool {
        try db.execute(
            sql: """
                UPDATE lyrics SET offsetMs = ?1 WHERE offsetMs <> ?1 AND EXISTS (
                    SELECT 1 FROM tracks t JOIN sync_song_keys k ON k.trackId = t.id
                    WHERE k.songKey = ?2 AND t.title = lyrics.trackTitle AND t.artist = lyrics.artist)
                """,
            arguments: [offsetMs, songKey]
        )
        return db.changesCount > 0
    }

    /// What the library held when synced changes were last matched to its songs, after the version of the matching itself, so an
    /// update that matches them differently does it over once.
    private static func tracksSignature(_ db: Database) throws -> String {
        let row = try Row.fetchOne(
            db,
            sql: "SELECT COUNT(*) AS n, COALESCE(MAX(id), 0) AS newest, COALESCE(SUM(id), 0) AS total, COALESCE(SUM(revision), 0) AS revisions FROM tracks"
        )
        let n: Int = row?["n"] ?? 0
        let newest: Int64 = row?["newest"] ?? 0
        let total: Int64 = row?["total"] ?? 0
        let revisions: Int64 = row?["revisions"] ?? 0
        return "\(matchingVersion)/\(n):\(newest):\(total):\(revisions)"
    }

    /// Re-resolves every synced playlist against the library as it now is, so an entry hidden for want of its file appears when the
    /// file does, and reapplies synced lyrics offsets, Get Info edits, album details and chosen covers to
    /// songs and lyrics that arrived since. Does nothing while the library is unchanged.
    static func resolveGhosts(_ db: Database) throws -> MaterializeOutcome {
        guard let caller = try caller(db) else { return MaterializeOutcome() }
        let signature = try tracksSignature(db)
        guard try SyncMeta.get(db, SyncMeta.tracksSignature) != signature else { return MaterializeOutcome() }
        var dirty = SyncDirty()
        dirty.playlists.formUnion(try SyncBase.ids(db, kind: SyncBase.playlist))
        dirty.playlists.formUnion(try String.fetchAll(db, sql: "SELECT syncId FROM playlists WHERE syncId IS NOT NULL"))
        dirty.scalars.formUnion(try SyncBase.ids(db, kind: SyncBase.scalar).filter { key in
            key.hasPrefix(lyricsPrefix) || key.hasPrefix(SongEditDocument.scalarPrefix) || key.hasPrefix(AlbumDetailsDocument.scalarPrefix)
                || key.hasPrefix(AlbumCoverDocument.scalarPrefix) || key.hasPrefix(AlbumGainDocument.scalarPrefix)
                || key.hasPrefix(HiddenSongDocument.scalarPrefix)
        })
        let outcome = try refresh(db, dirty: dirty, caller: caller)
        try SyncMeta.set(db, SyncMeta.tracksSignature, signature)
        return outcome
    }
}
