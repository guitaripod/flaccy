import FlaccyCore
import Foundation
import GRDB

public struct TrackRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable, Equatable {

    public static let databaseTableName = "tracks"

    public var id: Int64?
    public var fileURL: String
    public var title: String
    public var artist: String
    public var albumTitle: String
    public var albumArtist: String?
    public var trackNumber: Int
    /// The disc a server reported for its song; nil for a file in the library folder, whose disc
    /// comes from its path.
    public var discNumber: Int?
    public var duration: Double
    public var artworkData: Data?
    public var lastFMArtworkURL: String?
    public var musicBrainzID: String?
    public var albumMusicBrainzID: String?
    public var dateAdded: Date
    public var lastPlayed: Date?
    public var playCount: Int
    public var aiAnalyzed: Bool
    public var analysisAttemptedAt: Date?
    public var codec: String?
    public var bitDepth: Int?
    public var sampleRate: Int?
    public var channels: Int?
    public var loved: Bool = false
    public var lovedPendingOp: String?
    public var fileSize: Int64?
    public var fileModifiedMs: Int64?
    public var audioFingerprint: String?
    public var revision: Int = 1
    public var revisedAt: Date?
    /// The id of the `remoteServers` row this song lives on; nil for a file in the library folder.
    public var remoteServer: String?
    public var remoteSuffix: String?
    public var remoteSize: Int64?
    public var remoteCoverArt: String?
    public var remoteAlbumId: String?
    /// Whether the person asked to keep this remote song on the device.
    public var pinned: Bool = false
    /// The year the song's own file states; nil until its tags have been asked, empty when they name none.
    public var taggedYear: String?
    /// The genres the song's own file states, told apart from the unasked as `taggedYear` is.
    public var taggedGenre: String?

    public init(
        id: Int64? = nil,
        fileURL: String,
        title: String,
        artist: String,
        albumTitle: String,
        albumArtist: String? = nil,
        trackNumber: Int,
        discNumber: Int? = nil,
        duration: Double,
        artworkData: Data? = nil,
        lastFMArtworkURL: String? = nil,
        musicBrainzID: String? = nil,
        albumMusicBrainzID: String? = nil,
        dateAdded: Date,
        lastPlayed: Date? = nil,
        playCount: Int,
        aiAnalyzed: Bool,
        analysisAttemptedAt: Date? = nil,
        codec: String? = nil,
        bitDepth: Int? = nil,
        sampleRate: Int? = nil,
        channels: Int? = nil,
        loved: Bool = false,
        lovedPendingOp: String? = nil,
        fileSize: Int64? = nil,
        fileModifiedMs: Int64? = nil,
        audioFingerprint: String? = nil,
        revision: Int = 1,
        revisedAt: Date? = nil,
        remoteServer: String? = nil,
        remoteSuffix: String? = nil,
        remoteSize: Int64? = nil,
        remoteCoverArt: String? = nil,
        remoteAlbumId: String? = nil,
        pinned: Bool = false,
        tagged: SongDetails? = nil
    ) {
        self.id = id
        self.fileURL = fileURL
        self.title = title
        self.artist = artist
        self.albumTitle = albumTitle
        self.albumArtist = albumArtist
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.duration = duration
        self.artworkData = artworkData
        self.lastFMArtworkURL = lastFMArtworkURL
        self.musicBrainzID = musicBrainzID
        self.albumMusicBrainzID = albumMusicBrainzID
        self.dateAdded = dateAdded
        self.lastPlayed = lastPlayed
        self.playCount = playCount
        self.aiAnalyzed = aiAnalyzed
        self.analysisAttemptedAt = analysisAttemptedAt
        self.codec = codec
        self.bitDepth = bitDepth
        self.sampleRate = sampleRate
        self.channels = channels
        self.loved = loved
        self.lovedPendingOp = lovedPendingOp
        self.fileSize = fileSize
        self.fileModifiedMs = fileModifiedMs
        self.audioFingerprint = audioFingerprint
        self.revision = revision
        self.revisedAt = revisedAt
        self.remoteServer = remoteServer
        self.remoteSuffix = remoteSuffix
        self.remoteSize = remoteSize
        self.remoteCoverArt = remoteCoverArt
        self.remoteAlbumId = remoteAlbumId
        self.pinned = pinned
        self.taggedYear = tagged.map { $0.year ?? "" }
        self.taggedGenre = tagged.map { $0.genre ?? "" }
    }
}

public struct LightTrackRecord: Identifiable, Sendable, Equatable {

    public var id: Int64?
    public var fileURL: String
    public var title: String
    public var artist: String
    public var albumTitle: String
    public var albumArtist: String?
    public var trackNumber: Int
    public var discNumber: Int?
    public var duration: Double
    public var dateAdded: Date
    public var lastPlayed: Date?
    public var playCount: Int
    public var loved: Bool = false
    public var codec: String?
    public var bitDepth: Int?
    public var sampleRate: Int?
    public var channels: Int?
    public var fileModifiedMs: Int64?
    public var revision: Int = 1
    public var revisedAt: Date?
    public var taggedYear: String?
    public var taggedGenre: String?

    public init(
        id: Int64? = nil,
        fileURL: String,
        title: String,
        artist: String,
        albumTitle: String,
        albumArtist: String? = nil,
        trackNumber: Int,
        discNumber: Int? = nil,
        duration: Double,
        dateAdded: Date,
        lastPlayed: Date? = nil,
        playCount: Int,
        loved: Bool = false,
        codec: String? = nil,
        bitDepth: Int? = nil,
        sampleRate: Int? = nil,
        channels: Int? = nil,
        fileModifiedMs: Int64? = nil,
        revision: Int = 1,
        revisedAt: Date? = nil,
        tagged: SongDetails? = nil
    ) {
        self.id = id
        self.fileURL = fileURL
        self.title = title
        self.artist = artist
        self.albumTitle = albumTitle
        self.albumArtist = albumArtist
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.duration = duration
        self.dateAdded = dateAdded
        self.lastPlayed = lastPlayed
        self.playCount = playCount
        self.loved = loved
        self.codec = codec
        self.bitDepth = bitDepth
        self.sampleRate = sampleRate
        self.channels = channels
        self.fileModifiedMs = fileModifiedMs
        self.revision = revision
        self.revisedAt = revisedAt
        self.taggedYear = tagged.map { $0.year ?? "" }
        self.taggedGenre = tagged.map { $0.genre ?? "" }
    }
}

/// Read by place rather than by name. Every song of the library is read into one of these whenever the library changes, and
/// looking twenty-two columns up by name for each took most of that time.
extension LightTrackRecord: FetchableRecord {

    /// What a query selects for a light row, in the order `init(row:)` takes it.
    public static let columns: [Column] = [
        Column("id"), Column("fileURL"), Column("title"), Column("artist"),
        Column("albumTitle"), Column("albumArtist"), Column("trackNumber"), Column("discNumber"), Column("duration"),
        Column("dateAdded"), Column("lastPlayed"), Column("playCount"),
        Column("loved"), Column("codec"), Column("bitDepth"),
        Column("sampleRate"), Column("channels"),
        Column("fileModifiedMs"), Column("revision"), Column("revisedAt"),
        Column("taggedYear"), Column("taggedGenre"),
    ]

    /// Takes a row of exactly `columns`.
    public init(row: Row) throws {
        id = row[0]
        fileURL = row[1]
        title = row[2]
        artist = row[3]
        albumTitle = row[4]
        albumArtist = row[5]
        trackNumber = row[6]
        discNumber = row[7]
        duration = row[8]
        dateAdded = row[9]
        lastPlayed = row[10]
        playCount = row[11]
        loved = row[12]
        codec = row[13]
        bitDepth = row[14]
        sampleRate = row[15]
        channels = row[16]
        fileModifiedMs = row[17]
        revision = row[18]
        revisedAt = row[19]
        taggedYear = row[20]
        taggedGenre = row[21]
    }
}

/// The release credit a row belongs to, falling back to its own performing
/// artist for a row `DatabaseManager.resolveAlbumCredits()` has not settled yet.
extension TrackRecord {
    public var credit: String {
        guard let albumArtist, !albumArtist.isEmpty else { return artist }
        return albumArtist
    }
}

extension LightTrackRecord {
    public var credit: String {
        guard let albumArtist, !albumArtist.isEmpty else { return artist }
        return albumArtist
    }
}
