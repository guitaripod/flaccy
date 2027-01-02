import Foundation
import GRDB

public struct PlaylistRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable {

    public static let databaseTableName = "playlists"

    public var id: Int64?
    public var name: String
    public var createdAt: Date
    /// `private`, or `household` for a playlist shared with the server's whole household.
    public var visibility: String
    public var folderId: Int64?

    public init(
        id: Int64? = nil,
        name: String,
        createdAt: Date,
        visibility: String = "private",
        folderId: Int64? = nil
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.visibility = visibility
        self.folderId = folderId
    }
}

/// One level of playlist folders, local to this device. A folder's playlists
/// keep their own rows; deleting the folder only clears their `folderId`.
public struct PlaylistFolderRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable, Equatable {

    public static let databaseTableName = "playlistFolders"

    public var id: Int64?
    public var name: String
    public var position: Int
    public var createdAt: Date

    public init(
        id: Int64? = nil,
        name: String,
        position: Int,
        createdAt: Date
    ) {
        self.id = id
        self.name = name
        self.position = position
        self.createdAt = createdAt
    }
}

public struct PlaylistTrackRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable, Equatable {

    public static let databaseTableName = "playlistTracks"

    public var id: Int64?
    public var playlistId: Int64
    public var trackFileURL: String
    public var position: Int

    public init(
        id: Int64? = nil,
        playlistId: Int64,
        trackFileURL: String,
        position: Int
    ) {
        self.id = id
        self.playlistId = playlistId
        self.trackFileURL = trackFileURL
        self.position = position
    }
}

/// How many songs a playlist holds and how long the ones the library still
/// has play.
public struct PlaylistSummary: Sendable, Equatable {
    public let songCount: Int
    public let seconds: Double

    public init(songCount: Int, seconds: Double) {
        self.songCount = songCount
        self.seconds = seconds
    }
}

/// One song in a playlist: its row, and the library's row for the song, or
/// nil when the library no longer has it. A song the person hid keeps its place
/// and its row, and is not played.
public struct PlaylistEntry: Sendable, Equatable {
    public let record: PlaylistTrackRecord
    public let track: TrackRecord?
    public let isHidden: Bool

    public init(record: PlaylistTrackRecord, track: TrackRecord?, isHidden: Bool = false) {
        self.record = record
        self.track = track
        self.isHidden = isHidden
    }
}
