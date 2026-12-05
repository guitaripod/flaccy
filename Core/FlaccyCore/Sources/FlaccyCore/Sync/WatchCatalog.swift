import CryptoKit
import Foundation

/// What the phone knows about the songs it sent to the watch beyond the files themselves: each song's details as the
/// phone's library has them (so a Get Info edit shows on the wrist, though the file's tags never change), the level
/// each song plays at (its own volume plus Sound Check while that is on), where each song starts and stops, its
/// album's genre, and the person's playlists and smart playlists narrowed to the songs sent to the watch.
///
/// The phone writes it whole after every change and sends it as one file (`SyncKeys.kind` = `catalog`); the watch
/// keeps the newest one and lays it over what it reads from its files. Every song is keyed by its `SyncStem`, so the
/// FLAC on the phone and the AAC made from it on the watch are the same entry.
public struct WatchCatalog: Codable, Equatable, Sendable {

    /// A song's details as the phone's library has them.
    public struct Details: Codable, Equatable, Sendable {
        public var title: String
        public var artist: String
        public var album: String
        public var albumArtist: String?
        public var trackNumber: Int
        /// The album genre tag the phone's album page shows, which the watch's Genres list groups by.
        public var genre: String?

        public init(
            title: String, artist: String, album: String, albumArtist: String?, trackNumber: Int, genre: String? = nil
        ) {
            self.title = title
            self.artist = artist
            self.album = album
            self.albumArtist = albumArtist
            self.trackNumber = trackNumber
            self.genre = genre.flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    /// A playlist or a smart playlist as the watch shows it: its songs in play order, by stem.
    public struct Playlist: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var isSmart: Bool
        public var stems: [String]

        public init(id: String, name: String, isSmart: Bool, stems: [String]) {
            self.id = id
            self.name = name
            self.isSmart = isSmart
            self.stems = stems.map(canonicalSyncPath)
        }
    }

    /// Details of every song sent to the watch, by stem.
    public var details: [String: Details]
    /// The level a song plays at in tenths of a decibel, by stem; a song at 0 has no entry.
    public var levels: [String: Int]
    /// Playlists first, then smart playlists, each as the phone lists them; none is empty.
    public var playlists: [Playlist]
    /// Where a song starts and stops, by stem; a song that plays whole has no entry.
    public var times: [String: SongTimes]

    public init(
        details: [String: Details] = [:], levels: [String: Int] = [:], playlists: [Playlist] = [],
        times: [String: SongTimes] = [:]
    ) {
        self.details = Dictionary(details.map { (canonicalSyncPath($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
        self.levels = Dictionary(
            levels.filter { $0.value != 0 }.map { (canonicalSyncPath($0.key), SongGain.clamped($0.value)) },
            uniquingKeysWith: { first, _ in first }
        )
        self.playlists = playlists.filter { !$0.stems.isEmpty }
        self.times = Dictionary(
            times.filter { !$0.value.isEmpty && $0.value.isValid }.map { (canonicalSyncPath($0.key), $0.value) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Reads a catalog, one written before songs had times included.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        details = try container.decode([String: Details].self, forKey: .details)
        levels = try container.decode([String: Int].self, forKey: .levels)
        playlists = try container.decode([Playlist].self, forKey: .playlists)
        times = try container.decodeIfPresent([String: SongTimes].self, forKey: .times) ?? [:]
    }

    public static let empty = WatchCatalog()

    /// The catalog as it travels: sorted JSON, so the same catalog is always the same bytes and an unchanged one is
    /// never sent again.
    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)) ?? Data()
    }

    /// The name of `encoded` bytes: what the watch reports holding in its heartbeat, so the phone sends a catalog
    /// only when the watch's differs from the phone's, and sends it again to a watch that lost it.
    public static func digest(of encoded: Data) -> String {
        SHA256.hash(data: encoded).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// A catalog read back, nil for bytes it could not have written.
    public static func decoded(_ data: Data) -> WatchCatalog? {
        try? JSONDecoder().decode(WatchCatalog.self, from: data)
    }

    /// `items` with the phone's details laid over the ones read from the files; a song the phone said nothing about
    /// keeps its own, and its artwork, length and path never change.
    public func applyingDetails(to items: [MediaItem]) -> [MediaItem] {
        guard !details.isEmpty else { return items }
        return items.map { item in
            guard let details = details[SyncStem.of(item.relativePath)] else { return item }
            return MediaItem(
                relativePath: item.relativePath,
                title: details.title.isEmpty ? item.title : details.title,
                artist: details.artist.isEmpty ? item.artist : details.artist,
                albumTitle: details.album.isEmpty ? item.albumTitle : details.album,
                albumArtist: details.albumArtist.flatMap { $0.isEmpty ? nil : $0 } ?? item.albumArtist,
                trackNumber: details.trackNumber > 0 ? details.trackNumber : item.trackNumber,
                duration: item.duration,
                artworkData: item.artworkData
            )
        }
    }

    /// The album genre tag the phone has for the song at `path`.
    public func genre(forPath path: String) -> String? {
        details[SyncStem.of(path)]?.genre
    }

    /// Where the song at `path` starts and stops; empty when it plays whole.
    public func times(forPath path: String) -> SongTimes {
        times[SyncStem.of(path)] ?? SongTimes()
    }

    /// The level the song at `path` plays at, in tenths of a decibel.
    public func level(forPath path: String) -> Int {
        levels[SyncStem.of(path)] ?? 0
    }

    /// Each playlist with the songs of it that are among `items`, in the playlist's order; a playlist none of whose
    /// songs are here is left out.
    public func resolvedPlaylists(in items: [MediaItem]) -> [(playlist: Playlist, items: [MediaItem])] {
        guard !playlists.isEmpty else { return [] }
        let byStem = Dictionary(items.map { (SyncStem.of($0.relativePath), $0) }, uniquingKeysWith: { first, _ in first })
        return playlists.compactMap { playlist in
            let resolved = playlist.stems.compactMap { byStem[$0] }
            return resolved.isEmpty ? nil : (playlist, resolved)
        }
    }

    /// The player volume that plays a song at `tenths` of a decibel on a player that can only turn a song down: a
    /// lowered song is lowered by exactly that much, a raised one plays as it is.
    public static func attenuation(tenths: Int) -> Float {
        guard tenths < 0 else { return 1 }
        return Float(pow(10, Double(SongGain.clamped(tenths)) / 200))
    }
}
