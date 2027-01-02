import FlaccyCore
import Foundation
import GRDB

/// A song the person hid, with the key it is filed under.
public struct HiddenSong: Sendable, Equatable {
    public let key: String
    public let song: HiddenSongDocument
}

/// Songs the person hid: they leave the library, its albums, search, shuffle and stations, while their files and their rows
/// stay where they are. A song is hidden by its title, artist and album, so it stays hidden through a rescan, a move of its
/// file and every edition of the album, and a song of the same name on another album is left alone. Mirrors
/// `linux/library/src/db/hidden_songs.rs`.
extension DatabaseManager {

    /// Every hidden song, by title.
    public func hiddenSongs() throws -> [HiddenSong] {
        try dbQueue.read { db in try HiddenSongTable.all(db) }
    }

    /// Hides the songs at `fileURLs` and queues them for Flaccy Server. Returns the keys that were not hidden before, which is
    /// what Undo shows again.
    @discardableResult
    public func hideSongs(fileURLs: [String]) throws -> [String] {
        try dbQueue.write { db in
            let recorder = try ServerSyncRecorder(db, gate: serverSyncGate)
            var hidden: [String] = []
            for fileURL in fileURLs {
                guard let song = try HiddenSongTable.song(db, fileURL: fileURL) else { continue }
                let key = try HiddenSongTable.key(of: song)
                guard try HiddenSongTable.write(db, key: key, song: song) else { continue }
                try recorder?.scalar(key: HiddenSongDocument.scalarKey(songKey: key), value: song.json)
                hidden.append(key)
            }
            return hidden
        }
    }

    /// Shows hidden songs again, by key. Returns how many were hidden.
    @discardableResult
    public func showHiddenSongs(keys: [String]) throws -> Int {
        try dbQueue.write { db in
            let recorder = try ServerSyncRecorder(db, gate: serverSyncGate)
            var shown = 0
            for key in keys where try HiddenSongTable.clear(db, key: key) {
                try recorder?.scalarCleared(key: HiddenSongDocument.scalarKey(songKey: key))
                shown += 1
            }
            return shown
        }
    }

    /// The stored paths of the library's songs that are hidden.
    public func hiddenTrackPaths() throws -> Set<String> {
        try dbQueue.read { db in
            let hidden = try HiddenSongIndex(db)
            guard !hidden.isEmpty else { return [] }
            let rows = try Row.fetchAll(db, sql: "SELECT fileURL, title, artist, albumTitle FROM tracks")
            return Set(rows.compactMap { row in
                hidden.holds(title: row["title"], artist: row["artist"], album: row["albumTitle"]) ? row["fileURL"] : nil
            })
        }
    }

    /// `fetchAllTracks` without the songs the person hid.
    public func fetchShownTracks() throws -> [TrackRecord] {
        let hidden = try dbQueue.read { db in try HiddenSongIndex(db) }
        let tracks = try fetchAllTracks()
        guard !hidden.isEmpty else { return tracks }
        return tracks.filter { !hidden.holds(title: $0.title, artist: $0.artist, album: $0.albumTitle) }
    }

    /// Keeps a hidden song hidden under its new name when Get Info changes its title, artist or album. The old name stays
    /// hidden while another copy has it.
    static func carryHiddenSong(
        from before: TrackInfoValues, to after: TrackInfoValues, recorder: ServerSyncRecorder?, in db: Database
    ) throws {
        let old = HiddenSongDocument(title: before.title, artist: before.artist, album: before.albumTitle)
        let new = HiddenSongDocument(title: after.title, artist: after.artist, album: after.albumTitle)
        let (oldKey, newKey) = (try HiddenSongTable.key(of: old), try HiddenSongTable.key(of: new))
        guard oldKey != newKey, try HiddenSongTable.holds(db, key: oldKey) else { return }
        if try HiddenSongTable.write(db, key: newKey, song: new) {
            try recorder?.scalar(key: HiddenSongDocument.scalarKey(songKey: newKey), value: new.json)
        }
        let stillUsed = try Bool.fetchOne(
            db, sql: "SELECT EXISTS (SELECT 1 FROM tracks WHERE title = ? AND artist = ? AND albumTitle = ?)",
            arguments: [old.title, old.artist, old.album]
        ) ?? false
        if !stillUsed, try HiddenSongTable.clear(db, key: oldKey) {
            try recorder?.scalarCleared(key: HiddenSongDocument.scalarKey(songKey: oldKey))
        }
    }
}

/// Tells which songs are hidden. Most songs are told apart by their title alone, so a library is read through it without
/// working out every key.
struct HiddenSongIndex {

    private struct Place: Hashable {
        let artist: String
        let album: String
    }

    private var byTitle: [String: Set<Place>] = [:]

    init(_ db: Database) throws {
        self.init(try HiddenSongTable.all(db).map(\.song))
    }

    init(_ songs: [HiddenSongDocument]) {
        for song in songs {
            byTitle[LibraryHygiene.albumTitleKey(song.title), default: []].insert(Self.place(artist: song.artist, album: song.album))
        }
    }

    var isEmpty: Bool { byTitle.isEmpty }

    func holds(title: String, artist: String, album: String) -> Bool {
        guard !byTitle.isEmpty, let places = byTitle[LibraryHygiene.albumTitleKey(title)] else { return false }
        return places.contains(Self.place(artist: artist, album: album))
    }

    private static func place(artist: String, album: String) -> Place {
        Place(artist: LibraryHygiene.artistKey(artist), album: LibraryHygiene.consolidationBaseTitle(album))
    }
}

/// The `hiddenSongs` table: one row per song the person hid. It keeps its row ids, because SQLite tells nobody about a change
/// to a table without them and an open playlist page would go on showing the song.
enum HiddenSongTable {

    static func create(_ db: Database) throws {
        try db.create(table: "hiddenSongs") { t in
            t.column("songKey", .text).primaryKey()
            t.column("title", .text).notNull()
            t.column("artist", .text).notNull()
            t.column("album", .text).notNull()
        }
    }

    /// The key a hidden song is filed under.
    static func key(of song: HiddenSongDocument) throws -> String {
        try ServerCoreBridge.songKey(
            artistKey: LibraryHygiene.artistKey(song.artist),
            titleKey: LibraryHygiene.albumTitleKey(song.title) + "\u{1F}" + LibraryHygiene.consolidationBaseTitle(song.album)
        )
    }

    static func all(_ db: Database) throws -> [HiddenSong] {
        try Row.fetchAll(
            db, sql: "SELECT songKey, title, artist, album FROM hiddenSongs ORDER BY title COLLATE NOCASE, artist COLLATE NOCASE, songKey"
        ).map { row in
            HiddenSong(key: row["songKey"], song: HiddenSongDocument(title: row["title"], artist: row["artist"], album: row["album"]))
        }
    }

    static func song(_ db: Database, fileURL: String) throws -> HiddenSongDocument? {
        try Row.fetchOne(db, sql: "SELECT title, artist, albumTitle FROM tracks WHERE fileURL = ?", arguments: [fileURL]).map { row in
            HiddenSongDocument(title: row["title"], artist: row["artist"], album: row["albumTitle"])
        }
    }

    static func holds(_ db: Database, key: String) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM hiddenSongs WHERE songKey = ?)", arguments: [key]) ?? false
    }

    /// Files a song as hidden. True when it was not before.
    static func write(_ db: Database, key: String, song: HiddenSongDocument) throws -> Bool {
        try db.execute(
            sql: "INSERT OR IGNORE INTO hiddenSongs (songKey, title, artist, album) VALUES (?, ?, ?, ?)",
            arguments: [key, song.title, song.artist, song.album]
        )
        return db.changesCount > 0
    }

    static func clear(_ db: Database, key: String) throws -> Bool {
        try db.execute(sql: "DELETE FROM hiddenSongs WHERE songKey = ?", arguments: [key])
        return db.changesCount > 0
    }
}
