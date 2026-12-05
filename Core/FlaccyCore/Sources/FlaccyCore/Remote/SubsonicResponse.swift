import Foundation

/// Decodes the JSON a Subsonic server answers with into one envelope type.
///
/// Every payload is optional because a server answers only the call that was made, and
/// unknown fields are ignored so newer servers still decode. The fields a sync or playback
/// path depends on are typed; the rest of the protocol is left out on purpose.
///
/// Mirrored in Rust as `linux/shared/src/remote/subsonic_response.rs`, decoded from the same
/// fixtures in `Tests/FlaccyCoreTests/Fixtures/Subsonic`.
public enum SubsonicResponse {

    /// The object under `subsonic-response`.
    public struct Envelope: Decodable, Equatable, Sendable {
        public let status: String
        public let version: String?
        public let type: String?
        public let serverVersion: String?
        public let openSubsonic: Bool?
        public let error: ServerError?
        public let openSubsonicExtensions: [OpenSubsonicExtension]?
        public let musicFolders: MusicFolders?
        public let artists: ArtistsPayload?
        public let albumList2: AlbumList2?
        public let album: AlbumWithSongs?
        public let song: Child?
        public let searchResult3: SearchResult3?
        public let playlists: PlaylistsPayload?
        public let playlist: PlaylistWithEntries?
        public let scanStatus: ScanStatus?

        /// The typed failure when the server answered `failed`; nil for a successful answer.
        public var failure: SubsonicFailure? {
            guard status == "failed" else { return nil }
            return SubsonicFailure(code: error?.code ?? 0)
        }

        /// Whether the server lists an OpenSubsonic extension under this name.
        public func supports(extension name: String) -> Bool {
            openSubsonicExtensions?.contains { $0.name == name } ?? false
        }
    }

    public struct ServerError: Decodable, Equatable, Sendable {
        public let code: Int?
        public let message: String?
    }

    public struct OpenSubsonicExtension: Decodable, Equatable, Sendable {
        public let name: String
        public let versions: [Int]?
    }

    /// `getScanStatus`: whether the server is scanning, how many songs it holds and, on OpenSubsonic servers, when
    /// its library last changed.
    public struct ScanStatus: Decodable, Equatable, Sendable {
        public let scanning: Bool?
        public let count: Int64?
        public let lastScan: String?

        public init(scanning: Bool? = nil, count: Int64? = nil, lastScan: String? = nil) {
            self.scanning = scanning
            self.count = count
            self.lastScan = lastScan
        }
    }

    public struct MusicFolders: Decodable, Equatable, Sendable {
        public let musicFolder: [MusicFolder]?
    }

    public struct MusicFolder: Decodable, Equatable, Sendable {
        public let id: Int?
        public let name: String?
    }

    public struct ArtistsPayload: Decodable, Equatable, Sendable {
        public let index: [ArtistIndex]?
    }

    public struct ArtistIndex: Decodable, Equatable, Sendable {
        public let name: String?
        public let artist: [Artist]?
    }

    public struct Artist: Decodable, Equatable, Sendable {
        public let id: String?
        public let name: String?
        public let albumCount: Int?
        public let coverArt: String?
    }

    public struct AlbumList2: Decodable, Equatable, Sendable {
        public let album: [AlbumID3]?
    }

    public struct AlbumID3: Decodable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let artist: String?
        public let artistId: String?
        public let coverArt: String?
        public let songCount: Int?
        public let duration: Double?
        public let created: String?
        public let year: Int?
        public let genre: String?
        public let displayArtist: String?
    }

    /// An album from `getAlbum`: its `AlbumID3` fields beside its `song` list.
    public struct AlbumWithSongs: Decodable, Equatable, Sendable {
        public let album: AlbumID3
        public let song: [Child]?

        public init(from decoder: Decoder) throws {
            album = try AlbumID3(from: decoder)
            song = try decoder.container(keyedBy: SongKey.self).decodeIfPresent([Child].self, forKey: .song)
        }

        private enum SongKey: String, CodingKey {
            case song
        }
    }

    /// A song, as `song`, `search3` and album listings describe it. `starred`, `playCount` and `played`
    /// are the person's own state on that server. The three `flaccy*` fields
    /// come from Flaccy's own server and are absent on a server that does not run it.
    public struct Child: Decodable, Equatable, Sendable {
        public let id: String
        public let parent: String?
        public let title: String
        public let album: String?
        public let artist: String?
        public let track: Int?
        public let discNumber: Int?
        public let year: Int?
        public let genre: String?
        public let coverArt: String?
        public let size: Int64?
        public let contentType: String?
        public let suffix: String?
        public let duration: Double?
        public let bitRate: Int?
        public let bitDepth: Int?
        public let samplingRate: Int?
        public let channelCount: Int?
        public let path: String?
        public let albumId: String?
        public let artistId: String?
        public let type: String?
        public let created: String?
        public let musicBrainzId: String?
        public let displayArtist: String?
        public let displayAlbumArtist: String?
        /// When the person starred the song on the server; absent when they have not.
        public let starred: String?
        public let playCount: Int?
        /// When the song was last played, as the server records it (ISO 8601).
        public let played: String?
        public let flaccyFingerprint: String?
        public let flaccyRevision: Int?
        public let flaccyRevisedAt: String?
        /// OpenSubsonic `replayGain`: Flaccy Server measures every song, other servers pass on tags.
        public let replayGain: ReplayGain?
    }

    /// OpenSubsonic `replayGain` of a song, gains in dB against ``referenceLUFS`` and peaks at 1.0 full scale.
    public struct ReplayGain: Decodable, Equatable, Sendable {
        /// The loudness ReplayGain 2 gains are measured against.
        public static let referenceLUFS = -18.0

        public let trackGain: Double?
        public let albumGain: Double?
        public let trackPeak: Double?
        public let albumPeak: Double?

        public init(trackGain: Double?, albumGain: Double? = nil, trackPeak: Double?, albumPeak: Double? = nil) {
            self.trackGain = trackGain
            self.albumGain = albumGain
            self.trackPeak = trackPeak
            self.albumPeak = albumPeak
        }

        /// The song's integrated loudness the track gain stands for; nil without one.
        public var trackLUFS: Double? {
            trackGain.map { Self.referenceLUFS - $0 }
        }
    }

    public struct SearchResult3: Decodable, Equatable, Sendable {
        public let artist: [Artist]?
        public let album: [AlbumID3]?
        public let song: [Child]?
    }

    public struct PlaylistsPayload: Decodable, Equatable, Sendable {
        public let playlist: [Playlist]?
    }

    public struct Playlist: Decodable, Equatable, Sendable {
        public let id: String?
        public let name: String?
        public let songCount: Int?
        public let duration: Double?
        public let created: String?
        public let changed: String?
        public let coverArt: String?
        public let owner: String?
        public let isPublic: Bool?

        private enum CodingKeys: String, CodingKey {
            case id, name, songCount, duration, created, changed, coverArt, owner
            case isPublic = "public"
        }
    }

    /// A playlist from `getPlaylist`: its `Playlist` fields beside its `entry` songs.
    /// The Rust mirror has no `getPlaylist` payload yet.
    public struct PlaylistWithEntries: Decodable, Equatable, Sendable {
        public let playlist: Playlist
        public let entry: [Child]?

        public init(from decoder: Decoder) throws {
            playlist = try Playlist(from: decoder)
            entry = try decoder.container(keyedBy: EntryKey.self).decodeIfPresent([Child].self, forKey: .entry)
        }

        private enum EntryKey: String, CodingKey {
            case entry
        }
    }

    private struct Root: Decodable {
        let response: Envelope

        private enum CodingKeys: String, CodingKey {
            case response = "subsonic-response"
        }
    }

    /// Decodes one response body. Bytes that are not a `subsonic-response` object throw.
    public static func decode(_ data: Data) throws -> Envelope {
        try JSONDecoder().decode(Root.self, from: data).response
    }
}
