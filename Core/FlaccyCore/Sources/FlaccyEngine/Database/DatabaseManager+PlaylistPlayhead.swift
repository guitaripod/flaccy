import Foundation
import FlaccyCore
import GRDB
import MidgarCore

/// Where each playlist was left, on this device and on the ones that sync
/// with it. Every playhead is written locally at once so a playlist resumes
/// with no server, and a synced playlist also sends it as the scalar
/// `pref/playlist/<playlist id>`.
extension DatabaseManager {

    public func playlistPlayhead(playlistId: Int64) throws -> PlaylistPlayhead? {
        try dbQueue.read { db in try Self.playhead(db, playlistId: playlistId) }
    }

    /// `private`, or `household` once the playlist is shared with the server's household.
    public func playlistVisibility(playlistId: Int64) throws -> String {
        try dbQueue.read { db in
            try String.fetchOne(db, sql: "SELECT visibility FROM playlists WHERE id = ?", arguments: [playlistId]) ?? "private"
        }
    }

    /// Shares a playlist with the server's household, or takes it back to
    /// private. A synced playlist tells the server; one this device has never
    /// synced keeps it locally until it does.
    public func setPlaylistVisibility(playlistId: Int64, shared: Bool) throws {
        let visibility = shared ? "household" : "private"
        try dbQueue.write { db in
            try db.execute(
                sql: "UPDATE playlists SET visibility = ? WHERE id = ?", arguments: [visibility, playlistId]
            )
            try ServerSyncRecorder(db, gate: serverSyncGate)?.playlistVisibility(localId: playlistId, visibility: visibility)
        }
    }

    /// Hands `onChange` the playlist's playhead on the main queue: once now
    /// and again after every local or synced write, until cancelled.
    public func observePlaylistPlayhead(
        playlistId: Int64, onChange: @escaping @MainActor @Sendable (PlaylistPlayhead?) -> Void
    ) -> AnyDatabaseCancellable {
        ValueObservation
            .tracking { db in try Self.playhead(db, playlistId: playlistId) }
            .removeDuplicates()
            .start(
                in: dbQueue,
                scheduling: .async(onQueue: .main),
                onError: { error in
                    MidgarLog.error("Playhead observation failed: \(error.localizedDescription)", category: .database)
                },
                onChange: { head in
                    MainActor.assumeIsolated { onChange(head) }
                }
            )
    }

    /// Writes the place a playlist is playing at, keyed by the song's own
    /// identity, so another device finds it even though its playlist rows have
    /// other ids. Answers nil when the song is not in the playlist.
    @discardableResult
    public func recordPlaylistPlayhead(
        playlistId: Int64,
        trackFileURL: String,
        offsetSeconds: Double,
        playing: Bool,
        device: String
    ) throws -> PlaylistPlayhead? {
        try dbQueue.write { db in
            guard let place = try Self.place(db, playlistId: playlistId, trackFileURL: trackFileURL) else {
                return nil
            }
            let head = PlaylistPlayhead(
                entry: place.entry,
                songKey: place.songKey,
                index: place.index,
                offsetMs: max(0, Int((offsetSeconds * 1000).rounded())),
                state: playing ? .playing : .paused,
                device: device,
                updatedAt: serverSyncGate.nowMs
            )
            guard head.isValid else { return nil }
            try Self.write(db, playlistId: playlistId, head: head)
            if let syncID = try Self.playlistSyncID(db, playlistId: playlistId),
               let document = head.json,
               let recorder = try ServerSyncRecorder(db, gate: serverSyncGate) {
                try recorder.scalar(key: PlaylistPlayhead.scalarKey(playlistSyncID: syncID), value: document)
            }
            return head
        }
    }

    /// The song, its entry id and its zero-based place, read together so a
    /// playhead is one query.
    public struct PlaylistPlayheadPlace: Sendable, Equatable {
        public var entry: String?
        public var songKey: String
        public var index: Int

        public init(entry: String?, songKey: String, index: Int) {
            self.entry = entry
            self.songKey = songKey
            self.index = index
        }
    }

    public func playlistPlayheadPlace(playlistId: Int64, trackFileURL: String) throws -> PlaylistPlayheadPlace? {
        try dbQueue.read { db in try Self.place(db, playlistId: playlistId, trackFileURL: trackFileURL) }
    }

    static func playhead(_ db: Database, playlistId: Int64) throws -> PlaylistPlayhead? {
        guard let row = try Row.fetchOne(
            db,
            sql: """
                SELECT entryId, songKey, entryIndex, offsetMs, playing, device, updatedAt
                FROM playlistPlayheads WHERE playlistId = ?
                """,
            arguments: [playlistId]
        ) else {
            return nil
        }
        let head = PlaylistPlayhead(
            entry: row["entryId"],
            songKey: row["songKey"],
            index: row["entryIndex"],
            offsetMs: row["offsetMs"],
            state: (row["playing"] as Bool) ? .playing : .paused,
            device: row["device"],
            updatedAt: row["updatedAt"]
        )
        return head.isValid ? head : nil
    }

    static func write(_ db: Database, playlistId: Int64, head: PlaylistPlayhead) throws {
        try db.execute(
            sql: """
                INSERT INTO playlistPlayheads (playlistId, entryId, songKey, entryIndex, offsetMs, playing, device, updatedAt)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(playlistId) DO UPDATE SET
                    entryId = excluded.entryId, songKey = excluded.songKey, entryIndex = excluded.entryIndex,
                    offsetMs = excluded.offsetMs, playing = excluded.playing, device = excluded.device,
                    updatedAt = excluded.updatedAt
                """,
            arguments: [
                playlistId, head.entry, head.songKey, head.index, head.offsetMs,
                head.state == .playing, head.device, head.updatedAt,
            ]
        )
    }

    /// Applies a playhead that arrived from the server. Answers whether the
    /// playlist's stored place changed.
    static func applyRemotePlayhead(_ db: Database, syncID: String, head: PlaylistPlayhead) throws -> Bool {
        guard head.isValid, let playlistId = try Int64.fetchOne(
            db, sql: "SELECT id FROM playlists WHERE syncId = ?", arguments: [syncID]
        ) else {
            return false
        }
        let current = try Row.fetchOne(
            db, sql: "SELECT * FROM playlistPlayheads WHERE playlistId = ?", arguments: [playlistId]
        )
        if let current, (current["entryId"] as String?) == head.entry, (current["songKey"] as String) == head.songKey,
           (current["entryIndex"] as Int) == head.index, (current["offsetMs"] as Int) == head.offsetMs,
           (current["playing"] as Bool) == (head.state == .playing), (current["device"] as String) == head.device,
           (current["updatedAt"] as Int64) == head.updatedAt {
            return false
        }
        try write(db, playlistId: playlistId, head: head)
        return true
    }

    static func deletePlayhead(_ db: Database, playlistId: Int64) throws {
        try db.execute(sql: "DELETE FROM playlistPlayheads WHERE playlistId = ?", arguments: [playlistId])
    }

    private static func playlistSyncID(_ db: Database, playlistId: Int64) throws -> String? {
        try String.fetchOne(db, sql: "SELECT syncId FROM playlists WHERE id = ? AND syncId IS NOT NULL", arguments: [playlistId])
    }

    private static func place(_ db: Database, playlistId: Int64, trackFileURL: String) throws -> PlaylistPlayheadPlace? {
        guard let row = try Row.fetchOne(
            db,
            sql: """
                SELECT p.syncId AS entry, t.title AS title, t.artist AS artist,
                       (SELECT COUNT(*) FROM playlistTracks q
                        WHERE q.playlistId = p.playlistId
                          AND (q.position < p.position OR (q.position = p.position AND q.id < p.id))) AS place
                FROM playlistTracks p JOIN tracks t ON t.fileURL = p.trackFileURL
                WHERE p.playlistId = ? AND p.trackFileURL = ?
                ORDER BY p.position, p.id LIMIT 1
                """,
            arguments: [playlistId, trackFileURL]
        ) else {
            return nil
        }
        let songKey = try ServerSongIdentity.songKey(title: row["title"], artist: row["artist"])
        return PlaylistPlayheadPlace(entry: row["entry"], songKey: songKey, index: row["place"])
    }
}
