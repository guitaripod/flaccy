import Foundation

public struct Track: Sendable, Hashable, Identifiable {

    public var id: URL { fileURL }

    public private(set) var fileURL: URL
    public let title: String
    public let artist: String
    public let albumTitle: String
    /// The release credit, settled by `DatabaseManager.resolveAlbumCredits()`;
    /// nil for a track read straight off disk whose file carried no
    /// `ALBUMARTIST` tag.
    public let albumArtist: String?
    public let trackNumber: Int
    /// The disc a server reported for this song; nil for a file in the library folder, whose disc
    /// comes from its path.
    public let discNumber: Int?
    public let duration: TimeInterval
    public let artwork: PlatformImage?
    public let dbID: Int64?
    public var codec: String?
    public var bitDepth: Int?
    public var sampleRate: Int?
    public var channels: Int?
    public var loved: Bool = false
    public var playCount: Int = 0
    public var revision: Int = 1
    public var revisedAt: Date?
    public var fileModifiedMs: Int64?

    public init(
        fileURL: URL,
        title: String,
        artist: String,
        albumTitle: String,
        albumArtist: String?,
        trackNumber: Int,
        duration: TimeInterval,
        artwork: PlatformImage?,
        dbID: Int64?,
        codec: String? = nil,
        bitDepth: Int? = nil,
        sampleRate: Int? = nil,
        channels: Int? = nil,
        loved: Bool = false,
        playCount: Int = 0,
        revision: Int = 1,
        revisedAt: Date? = nil,
        fileModifiedMs: Int64? = nil,
        discNumber: Int? = nil
    ) {
        self.fileURL = fileURL
        self.title = title
        self.artist = artist
        self.albumTitle = albumTitle
        self.albumArtist = albumArtist
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.duration = Self.playableDuration(duration)
        self.artwork = artwork
        self.dbID = dbID
        self.codec = codec
        self.bitDepth = bitDepth
        self.sampleRate = sampleRate
        self.channels = channels
        self.loved = loved
        self.playCount = playCount
        self.revision = revision
        self.revisedAt = revisedAt
        self.fileModifiedMs = fileModifiedMs
    }

    /// The same song in a file elsewhere.
    public func moved(to fileURL: URL) -> Track {
        var song = self
        song.fileURL = fileURL
        return song
    }

    public static let losslessCodecs: Set<String> = ["FLAC", "ALAC", "WAV", "AIFF"]

    /// The release this track is filed under, falling back to its performing
    /// artist for a track no credit pass has reached.
    public var credit: String {
        guard let albumArtist, !albumArtist.isEmpty else { return artist }
        return albumArtist
    }

    public var isLossless: Bool {
        guard let codec else { return false }
        return Self.losslessCodecs.contains(codec.uppercased())
    }

    public var qualityBadge: String? {
        guard let codec else { return nil }
        var detail: String?
        if let bitDepth, let sampleRate {
            detail = "\(Self.formatBitDepth(bitDepth))/\(Self.formatSampleRate(sampleRate))"
        } else if let sampleRate {
            detail = Self.formatSampleRate(sampleRate)
        }
        guard let detail else { return codec }
        return "\(codec) · \(detail)"
    }

    /// The depth in the digits the rate beside it is written in, so a reader of Arabic or Persian numerals never
    /// meets «24/٩٦».
    private static func formatBitDepth(_ bits: Int) -> String {
        bits.formatted(.number.grouping(.never))
    }

    /// The rate in kilohertz in the reader's own notation: "44.1" in English, "44,1" in German.
    private static func formatSampleRate(_ hz: Int) -> String {
        (Double(hz) / 1000).formatted(.number.precision(.fractionLength(0...1)).grouping(.never))
    }

    /// A length every reader can turn into whole seconds: AVFoundation reports an infinite or
    /// negative length for some damaged files, and `Int(_:)` traps on anything that is not finite.
    static func playableDuration(_ seconds: TimeInterval) -> TimeInterval {
        seconds.isFinite && seconds > 0 ? seconds : 0
    }

    public static func == (lhs: Track, rhs: Track) -> Bool {
        lhs.fileURL == rhs.fileURL
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(fileURL)
    }

    /// The song filed under another title of its release, still by its own performer.
    public func relabeled(albumTitle: String) -> Track {
        guard albumTitle != self.albumTitle else { return self }
        return Track(
            fileURL: fileURL,
            title: title,
            artist: artist,
            albumTitle: albumTitle,
            albumArtist: albumArtist,
            trackNumber: trackNumber,
            duration: duration,
            artwork: artwork,
            dbID: dbID,
            codec: codec,
            bitDepth: bitDepth,
            sampleRate: sampleRate,
            channels: channels,
            loved: loved,
            playCount: playCount,
            revision: revision,
            revisedAt: revisedAt,
            fileModifiedMs: fileModifiedMs,
            discNumber: discNumber
        )
    }
}
