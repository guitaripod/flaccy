import Foundation

/// How one level of playlist folders and the playlists inside them are ordered.
/// Mirrored in Rust as `linux/shared/src/playlist_folders.rs`.
public enum PlaylistFolders {

    public struct Folder: Equatable, Sendable {
        public let id: Int64
        public let name: String
        public let position: Int
        public let createdAt: Date

        public init(id: Int64, name: String, position: Int, createdAt: Date) {
            self.id = id
            self.name = name
            self.position = position
            self.createdAt = createdAt
        }
    }

    public struct Playlist: Equatable, Sendable {
        public let id: Int64
        public let folderId: Int64?
        public let createdAt: Date

        public init(id: Int64, folderId: Int64?, createdAt: Date) {
            self.id = id
            self.folderId = folderId
            self.createdAt = createdAt
        }
    }

    public struct Group: Equatable, Sendable {
        public let folder: Folder?
        public let smartPlaylistIds: [Int64]
        public let playlistIds: [Int64]

        public init(folder: Folder?, smartPlaylistIds: [Int64] = [], playlistIds: [Int64]) {
            self.folder = folder
            self.smartPlaylistIds = smartPlaylistIds
            self.playlistIds = playlistIds
        }
    }

    public static func orderedFolders(_ folders: [Folder]) -> [Folder] {
        folders.sorted { lhs, rhs in
            if lhs.position != rhs.position { return lhs.position < rhs.position }
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id < rhs.id
        }
    }

    /// The root group first (smart playlists, then unfiled playlists, newest
    /// first), then one group per folder in folder order, each holding its
    /// playlists newest first. A playlist whose folder is gone belongs to root.
    public static func groups(
        folders: [Folder], playlists: [Playlist], smartPlaylistIds: [Int64] = []
    ) -> [Group] {
        let ordered = orderedFolders(folders)
        let known = Set(ordered.map(\.id))
        func newestFirst(_ lhs: Playlist, _ rhs: Playlist) -> Bool {
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
            return lhs.id > rhs.id
        }
        let root = playlists
            .filter { playlist in playlist.folderId.map { !known.contains($0) } ?? true }
            .sorted(by: newestFirst)
            .map(\.id)
        var groups = [Group(folder: nil, smartPlaylistIds: smartPlaylistIds, playlistIds: root)]
        for folder in ordered {
            let members = playlists
                .filter { $0.folderId == folder.id }
                .sorted(by: newestFirst)
                .map(\.id)
            groups.append(Group(folder: folder, playlistIds: members))
        }
        return groups
    }
}
