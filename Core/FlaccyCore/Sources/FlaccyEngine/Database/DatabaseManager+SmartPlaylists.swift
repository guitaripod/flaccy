import Foundation
import MidgarCore
import FlaccyCore
import GRDB

/// A smart playlist as stored: its name and its rules as JSON (`SmartPlaylistRules`). Its songs are never stored; they
/// are worked out from the library whenever they are read, so the playlist follows every play, love, edit and import.
/// Flaccy Server carries each one under `pref/smart/<syncId>` (`SmartPlaylistDocument`).
public struct SmartPlaylistRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable, Equatable {

    public static let databaseTableName = "smartPlaylists"

    public var id: Int64?
    public var name: String
    public var rules: String
    public var createdAt: Date
    /// The id the playlist has on Flaccy Server and every linked device.
    public var syncId: String?

    public init(id: Int64? = nil, name: String, rules: String, createdAt: Date, syncId: String? = nil) {
        self.id = id
        self.name = name
        self.rules = rules
        self.createdAt = createdAt
        self.syncId = syncId
    }

    /// The stored rules, or rules that match nothing when the JSON cannot be read.
    public var decodedRules: SmartPlaylistRules {
        SmartPlaylistRules.decoded(rules) ?? SmartPlaylistRules(conditions: [SmartCondition(field: .title, op: .is, text: "\u{0}")])
    }
}

/// A smart playlist's songs as the library has them now: their file URLs in play order, and how long they play.
public struct SmartPlaylistSongs: Sendable, Equatable {
    public let fileURLs: [String]
    public let seconds: Double

    public init(fileURLs: [String], seconds: Double) {
        self.fileURLs = fileURLs
        self.seconds = seconds
    }
}

extension DatabaseManager {

    @discardableResult
    public func createSmartPlaylist(name: String, rules: SmartPlaylistRules) throws -> SmartPlaylistRecord {
        try dbQueue.write { db in
            let record = try SmartPlaylistRecord(name: name, rules: rules.encoded(), createdAt: Date(), syncId: Self.newSmartSyncID())
                .insertAndFetch(db, as: SmartPlaylistRecord.self)
            try recordSmartPlaylistChange(record, syncID: record.syncId, in: db)
            return record
        }
    }

    public func updateSmartPlaylist(id: Int64, name: String, rules: SmartPlaylistRules) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE smartPlaylists SET name = ?, rules = ? WHERE id = ?", arguments: [name, rules.encoded(), id])
            let record = try SmartPlaylistRecord.fetchOne(db, id: id)
            try recordSmartPlaylistChange(record, syncID: record?.syncId, in: db)
        }
    }

    public func deleteSmartPlaylist(id: Int64) throws {
        try dbQueue.write { db in
            let syncID = try SmartPlaylistRecord.fetchOne(db, id: id)?.syncId
            _ = try SmartPlaylistRecord.deleteOne(db, id: id)
            try recordSmartPlaylistChange(nil, syncID: syncID, in: db)
        }
    }

    /// A fresh id for a smart playlist, the form `pref/smart/` keys use.
    static func newSmartSyncID() -> String {
        UUID().uuidString.lowercased()
    }

    private func recordSmartPlaylistChange(_ record: SmartPlaylistRecord?, syncID: String?, in db: Database) throws {
        guard let syncID, let recorder = try ServerSyncRecorder(db, gate: serverSyncGate) else { return }
        try Self.recordSmartPlaylist(syncID: syncID, record: record, recorder: recorder)
    }

    public func fetchSmartPlaylists() throws -> [SmartPlaylistRecord] {
        try dbQueue.read { db in try Self.smartPlaylists(db) }
    }

    public func fetchSmartPlaylist(id: Int64) throws -> SmartPlaylistRecord? {
        try dbQueue.read { db in try SmartPlaylistRecord.fetchOne(db, id: id) }
    }

    /// Hands `onChange` every smart playlist, newest first, on the main queue: once now and after every change.
    public func observeSmartPlaylists(
        onChange: @escaping @MainActor @Sendable ([SmartPlaylistRecord]) -> Void
    ) -> AnyDatabaseCancellable {
        ValueObservation
            .tracking { db in try Self.smartPlaylists(db) }
            .removeDuplicates()
            .start(
                in: dbQueue,
                scheduling: .async(onQueue: .main),
                onError: { error in
                    MidgarLog.error("Smart playlists observation failed: \(error.localizedDescription)", category: .database)
                },
                onChange: { records in
                    MainActor.assumeIsolated { onChange(records) }
                }
            )
    }

    /// The songs `rules` pick from the library now.
    public func smartPlaylistSongs(rules: SmartPlaylistRules, now: Date = Date()) throws -> SmartPlaylistSongs {
        let (tracks, infos) = try dbQueue.read { db in try Self.lightweightAlbumRows(db) }
        return Self.smartSongs(rules: rules, tracks: tracks, infos: infos, now: now)
    }

    /// Every smart playlist's songs now, by id, for the list's counts and lengths, read from the library once.
    public func smartPlaylistSummaries(now: Date = Date()) throws -> [Int64: SmartPlaylistSongs] {
        let (records, tracks, infos) = try dbQueue.read { db in
            let rows = try Self.lightweightAlbumRows(db)
            return (try Self.smartPlaylists(db), rows.0, rows.1)
        }
        let library = Self.smartLibrary(tracks: tracks, infos: infos)
        var summaries: [Int64: SmartPlaylistSongs] = [:]
        for record in records {
            guard let id = record.id else { continue }
            summaries[id] = Self.picked(record.decodedRules.songs(from: library, now: Self.epoch(now)))
        }
        return summaries
    }

    /// Hands `onChange` the smart playlist's songs on the main queue: once now and again after every change to the
    /// library, its album details or the playlist's rules, or nil once the playlist is gone. The library is read on
    /// the database queue; the rules run after it is released.
    public func observeSmartPlaylistSongs(
        id: Int64, onChange: @escaping @MainActor @Sendable (SmartPlaylistSongs?) -> Void
    ) -> AnyDatabaseCancellable {
        ValueObservation
            .tracking { db -> SmartSource? in
                guard let record = try SmartPlaylistRecord.fetchOne(db, id: id) else { return nil }
                let rows = try Self.lightweightAlbumRows(db)
                return SmartSource(rules: record.decodedRules, tracks: rows.0, infos: rows.1)
            }
            .map { source in
                source.map { Self.smartSongs(rules: $0.rules, tracks: $0.tracks, infos: $0.infos, now: Date()) }
            }
            .removeDuplicates()
            .start(
                in: dbQueue,
                scheduling: .async(onQueue: .main),
                onError: { error in
                    MidgarLog.error("Smart playlist songs observation failed: \(error.localizedDescription)", category: .database)
                },
                onChange: { songs in
                    MainActor.assumeIsolated { onChange(songs) }
                }
            )
    }

    private struct SmartSource: @unchecked Sendable {
        let rules: SmartPlaylistRules
        let tracks: [LightTrackRecord]
        let infos: [String: AlbumInfoRecord]
    }

    private static func smartPlaylists(_ db: Database) throws -> [SmartPlaylistRecord] {
        try SmartPlaylistRecord.order(Column("createdAt").desc, Column("id").desc).fetchAll(db)
    }

    static func smartSongs(
        rules: SmartPlaylistRules, tracks: [LightTrackRecord], infos: [String: AlbumInfoRecord], now: Date
    ) -> SmartPlaylistSongs {
        picked(rules.songs(from: smartLibrary(tracks: tracks, infos: infos), now: epoch(now)))
    }

    /// The library as the rules read it: each song with the year and genre of the album it is grouped under, exactly as
    /// the album page shows them.
    static func smartLibrary(
        tracks: [LightTrackRecord], infos: [String: AlbumInfoRecord]
    ) -> [SmartSong] {
        var songs: [SmartSong] = []
        songs.reserveCapacity(tracks.count)
        for group in groupedAlbums(tracks, albumInfoByKey: infos) {
            let year = SmartSong.year(fromText: group.album?.year)
            let genre = group.album?.genre.flatMap { $0.isEmpty ? nil : $0 }
            for track in group.tracks {
                songs.append(SmartSong(
                    key: track.fileURL, title: track.title, artist: track.artist, album: track.albumTitle,
                    albumArtist: track.albumArtist, genre: genre, year: year, plays: track.playCount, duration: track.duration,
                    dateAdded: epoch(track.dateAdded), lastPlayed: track.lastPlayed.map(epoch), loved: track.loved,
                    lossless: LibraryHygiene.isLossless(track.codec), disc: track.discNumber, track: track.trackNumber
                ))
            }
        }
        return songs
    }

    private static func picked(_ songs: [SmartSong]) -> SmartPlaylistSongs {
        SmartPlaylistSongs(fileURLs: songs.map(\.key), seconds: songs.reduce(0) { $0 + $1.duration })
    }

    private static func epoch(_ date: Date) -> Int64 {
        Int64(date.timeIntervalSince1970.rounded(.down))
    }
}
