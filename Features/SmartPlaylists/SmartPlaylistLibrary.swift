import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// A smart playlist as a list shows it: its name, its rules read back, how many songs it picks now and how long they
/// play, and the albums its cover shows. Two items are the same playlist when their ids match.
nonisolated struct SmartPlaylistItem: Hashable, Sendable {
    let id: Int64
    let name: String
    let summary: String
    let songCount: Int
    let seconds: Double
    let covers: [CoverKey]

    nonisolated struct CoverKey: Hashable, Sendable {
        let title: String
        let artist: String
    }

    nonisolated static func == (lhs: SmartPlaylistItem, rhs: SmartPlaylistItem) -> Bool {
        lhs.id == rhs.id
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    /// Whether a row showing `self` must be drawn again to show `other`.
    nonisolated func drawsDifferently(from other: SmartPlaylistItem) -> Bool {
        name != other.name || summary != other.summary || songCount != other.songCount || seconds != other.seconds
            || covers != other.covers
    }
}

/// Smart playlists for the iPhone, iPad and Mac: making, changing and deleting them, and turning the songs their rules
/// pick into the library's tracks. The rules live in `SmartPlaylistRules`, the storage in
/// `DatabaseManager+SmartPlaylists`.
@MainActor
enum SmartPlaylistLibrary {

    /// Posted after a smart playlist is made, changed or deleted, with its id (`idKey`).
    nonisolated static let didChange = Notification.Name("com.midgarcorp.flaccy.SmartPlaylistsDidChange")
    nonisolated static let idKey = "id"

    /// The playback context a smart playlist plays under. Its id never reads as a playlist's number, so resume and
    /// Jump Back In leave it alone instead of opening the wrong playlist.
    static func context(id: Int64, name: String) -> PlaybackContext {
        PlaybackContext(kind: .playlist, id: "smart:\(id)", title: name, subtitle: "")
    }

    /// Stores what the editor holds as a new smart playlist, or over `id`. Returns the playlist's id, or nil while the
    /// form has a problem.
    static func save(_ form: SmartPlaylistForm, over id: Int64?) throws -> Int64? {
        guard let rules = form.rules(newSeed: UInt64.random(in: .min ... .max)) else { return nil }
        let name = form.cleanedName
        let saved: Int64?
        if let id {
            try DatabaseManager.shared.updateSmartPlaylist(id: id, name: name, rules: rules)
            saved = id
        } else {
            saved = try DatabaseManager.shared.createSmartPlaylist(name: name, rules: rules).id
        }
        MidgarLog.info("Smart playlist \(saved.map(String.init) ?? "?") saved with \(rules.conditions.count) rules", category: .database)
        NotificationCenter.default.post(name: didChange, object: nil, userInfo: saved.map { [idKey: $0] })
        return saved
    }

    static func delete(id: Int64) throws {
        try DatabaseManager.shared.deleteSmartPlaylist(id: id)
        MidgarLog.info("Smart playlist \(id) deleted", category: .database)
        NotificationCenter.default.post(name: didChange, object: nil, userInfo: [idKey: id])
    }

    /// The library's tracks for `songs`, in their order. A song the library no longer lists is left out.
    static func tracks(_ songs: SmartPlaylistSongs) -> [Track] {
        resolve(songs.fileURLs, in: Library.shared.allTracks)
    }

    /// A smart playlist and its tracks now, read off the main actor.
    static func load(id: Int64) async -> (record: SmartPlaylistRecord, tracks: [Track])? {
        let pool = Library.shared.allTracks
        return await Task.detached(priority: .userInitiated) {
            guard let record = try? DatabaseManager.shared.fetchSmartPlaylist(id: id),
                  let songs = try? DatabaseManager.shared.smartPlaylistSongs(rules: record.decodedRules) else { return nil }
            return (record, resolve(songs.fileURLs, in: pool))
        }.value
    }

    /// Every smart playlist with its songs worked out now, newest first, read off the main actor.
    static func items() async -> [SmartPlaylistItem] {
        let pool = Library.shared.allTracks
        let worked = await Task.detached(priority: .utility) { work(pool: pool) }.value
        return worked.map { entry in
            SmartPlaylistItem(
                id: entry.id, name: entry.record.name, summary: SmartPlaylistCopy.summary(entry.record.decodedRules),
                songCount: entry.songs.fileURLs.count, seconds: entry.songs.seconds, covers: entry.covers
            )
        }
    }

    private struct Worked: Sendable {
        let id: Int64
        let record: SmartPlaylistRecord
        let songs: SmartPlaylistSongs
        let covers: [SmartPlaylistItem.CoverKey]
    }

    nonisolated private static func work(pool: [Track]) -> [Worked] {
        do {
            let records = try DatabaseManager.shared.fetchSmartPlaylists()
            guard !records.isEmpty else { return [] }
            let summaries = try DatabaseManager.shared.smartPlaylistSummaries()
            let byPath = index(pool)
            return records.compactMap { record in
                guard let id = record.id else { return nil }
                let songs = summaries[id] ?? SmartPlaylistSongs(fileURLs: [], seconds: 0)
                let tracks = songs.fileURLs.prefix(200).compactMap { byPath[$0] }
                let covers = PlaylistCover.mosaicAlbums(tracks.map { (title: $0.albumTitle, artist: $0.artist) })
                    .map { SmartPlaylistItem.CoverKey(title: $0.title, artist: $0.artist) }
                return Worked(id: id, record: record, songs: songs, covers: covers)
            }
        } catch {
            MidgarLog.error("Smart playlists could not be read: \(error.localizedDescription)", category: .database)
            return []
        }
    }

    nonisolated static func resolve(_ paths: [String], in pool: [Track]) -> [Track] {
        let byPath = index(pool)
        return paths.compactMap { byPath[$0] }
    }

    nonisolated private static func index(_ pool: [Track]) -> [String: Track] {
        Dictionary(pool.map { (LibraryPaths.relativePath(of: $0.fileURL), $0) }, uniquingKeysWith: { first, _ in first })
    }
}
