import FlaccyCore
import Foundation

/// Makes playlists of this library from the files other players write. `list` looks up the songs a file names, which takes
/// a moment in a large library and changes nothing, and `save` then puts them in a playlist.
///
/// The same file imported again, once more of its music is here, fills in the playlist it made, each song in its place.
/// That is the playlist of its name that holds nothing but songs of the file, in the file's order. One that holds anything
/// else stays as it is, and the import gets a number.
///
/// Mirrored in Rust as `linux/library/src/playlist_import.rs`.
public struct PlaylistImport: Sendable {

    public struct Song: Sendable {
        /// What the library stores the song under: its path below the library folder, or its address on a server.
        public let path: String
        public let title: String
        public let artist: String
        public let album: String
        public let seconds: Double

        public init(path: String, title: String, artist: String, album: String, seconds: Double) {
            self.path = path
            self.title = title
            self.artist = artist
            self.album = album
            self.seconds = seconds
        }
    }

    /// What a file names, each song once and in its order.
    public struct List: Equatable, Sendable {
        public let name: String
        /// The stored paths of the songs the library has.
        public let found: [String]
        /// What the file calls the others.
        public let missing: [String]
    }

    /// The playlist a list went into, and how many songs that added to it.
    public struct Saved: Equatable, Sendable {
        public let id: Int64
        public let name: String
        public let added: Int

        public init(id: Int64, name: String, added: Int) {
            self.id = id
            self.name = name
            self.added = added
        }
    }

    private let songs: [Song]
    private let root: String?
    private let stored: [String: Int]
    private var matcher: PlaylistMatcher

    /// `root` is the library folder, for a list on the same computer whose paths lead there.
    public init(_ songs: [Song], root: String? = nil) {
        self.songs = songs
        self.root = root
        stored = Dictionary(songs.enumerated().map { ($1.path, $0) }, uniquingKeysWith: { first, _ in first })
        matcher = PlaylistMatcher(songs.map { song in
            PlaylistMatcher.Song(
                path: RemoteTrackPath.isRemote(song.path) ? nil : song.path, title: song.title, artist: song.artist,
                album: song.album, seconds: song.seconds
            )
        })
    }

    /// What the playlist file in `data` names, or nil when it names no songs. `folder` is where the file lies, for a list
    /// whose paths start there. A file from before Unicode is taken in the reading that finds the most songs.
    public mutating func list(in data: Data, named fileName: String, from folder: String? = nil) -> List? {
        var best: List?
        for file in PlaylistFile.readings(of: data, named: fileName) where !file.entries.isEmpty {
            let list = lookUp(file, from: folder)
            if best.map({ list.found.count > $0.found.count }) ?? true { best = list }
        }
        return best
    }

    private mutating func lookUp(_ file: PlaylistFile, from folder: String?) -> List {
        var found: [String] = [], missing: [PlaylistFile.Entry] = []
        for (entry, match) in zip(file.entries, matcher.songs(for: file.entries)) {
            if let index = song(at: entry.path, from: folder) ?? match {
                found.append(songs[index].path)
            } else {
                missing.append(entry)
            }
        }
        return List(name: file.name, found: Self.once(found), missing: Self.once(PlaylistFile.shownNames(of: missing)))
    }

    private static func once(_ names: [String]) -> [String] {
        PlaylistEditing.addition(existing: [], adding: names).added
    }

    /// The song `path` leads to letter for letter: by its address on a server, as Flaccy writes it, or by its place in the
    /// library folder.
    private func song(at path: String, from folder: String?) -> Int? {
        if RemoteTrackPath.isRemote(path) { return stored[path] }
        guard let root, let place = Self.place(path, from: folder), place.hasPrefix(root + "/") else { return nil }
        return stored[String(place.dropFirst(root.count + 1))]
    }

    /// `path` from the top of the disk, or nil for one that says nothing without knowing where the list lies.
    private static func place(_ path: String, from folder: String?) -> String? {
        var path = path
        if path.hasPrefix("file://") {
            path = String(path.dropFirst(7))
            path = path.removingPercentEncoding ?? path
        }
        guard !path.isEmpty, let whole = path.hasPrefix("/") ? path : folder.map({ $0 + "/" + path }) else { return nil }
        var parts: [Substring] = []
        for part in whole.split(separator: "/") where part != "." {
            if part == ".." { _ = parts.popLast() } else { parts.append(part) }
        }
        return "/" + parts.joined(separator: "/")
    }

    /// Puts what was found of `list` into a playlist and says which, or answers nil when nothing was, since an empty
    /// playlist helps nobody.
    public static func save(_ list: List, in database: DatabaseManager) throws -> Saved? {
        guard !list.found.isEmpty else { return nil }
        let playlists = try database.fetchAllPlaylists()
        var name = list.name
        var number = 1
        while true {
            let namesakes = playlists.filter { HomeKeys.fold($0.name) == HomeKeys.fold(name) }
            for playlist in namesakes {
                guard let id = playlist.id, let added = try database.completePlaylist(id: id, with: list.found) else { continue }
                return Saved(id: id, name: playlist.name, added: added.count)
            }
            if namesakes.isEmpty {
                let playlist = try database.createPlaylist(name: name, trackFileURLs: list.found)
                return playlist.id.map { Saved(id: $0, name: name, added: list.found.count) }
            }
            number += 1
            name = "\(list.name) \(number)"
        }
    }
}
