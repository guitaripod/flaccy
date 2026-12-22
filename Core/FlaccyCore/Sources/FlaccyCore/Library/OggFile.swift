import Foundation

/// What an Ogg file says of the sound in it, read from the first packet of its stream.
///
/// `AVAudioFile` tells the same of every format an iPhone plays but Vorbis, which only the player decodes there. Such a song had
/// no codec, sample rate or channels on an iPhone, while the Mac showed all three.
public struct OggStreamInfo: Equatable, Sendable {

    public let codec: String
    public let sampleRate: Int
    public let channels: Int

    /// Nil when the file at `url` is no Ogg file, and when it carries anything but Vorbis or Opus.
    public init?(of url: URL) {
        guard let song = SongBytes(url) else { return nil }
        var packets = OggPackets(song: song, offset: 0)
        guard let head = packets.next() else { return nil }
        self.init(head: head)
    }

    private init?(head: [UInt8]) {
        if head.starts(with: Self.vorbis), head.count >= 16 {
            let rate = head[12..<16].reversed().reduce(0) { $0 << 8 | Int($1) }
            self.init(codec: "OGG", sampleRate: rate, channels: Int(head[11]))
        } else if head.starts(with: Self.opus), head.count >= 10 {
            self.init(codec: "OPUS", sampleRate: Self.opusRate, channels: Int(head[9]))
        } else {
            return nil
        }
    }

    private init?(codec: String, sampleRate: Int, channels: Int) {
        guard sampleRate > 0, channels > 0 else { return nil }
        self.codec = codec
        self.sampleRate = sampleRate
        self.channels = channels
    }

    private static let vorbis = [0x01] + Array("vorbis".utf8)
    private static let opus = Array("OpusHead".utf8)

    /// The rate Opus always plays at. The one in its header is that of the recording it was made from.
    private static let opusRate = 48_000
}

/// The packets of the first stream in an Ogg file, put together from the pages they were cut into.
struct OggPackets {

    static let magic = Array("OggS".utf8)

    private let song: SongBytes
    private var nextPage: Int
    private var stream: ArraySlice<UInt8>?
    private var segments: ArraySlice<UInt8> = []
    private var segmentStart = 0

    init(song: SongBytes, offset: Int) {
        self.song = song
        nextPage = offset
    }

    mutating func next() -> [UInt8]? {
        var packet: [UInt8] = []
        while packet.count <= ArtworkLocalRules.maximumFileBytes {
            if segments.isEmpty, !openNextPage() { return nil }
            let whole = segments.prefix { $0 == 255 }.count
            let ends = whole < segments.count
            let taken = segments.prefix(whole + (ends ? 1 : 0))
            let length = taken.reduce(0) { $0 + Int($1) }
            guard let bytes = song.bytes(at: segmentStart, count: length) else { return nil }
            packet += bytes
            segments = segments.dropFirst(taken.count)
            segmentStart += length
            if ends { return packet }
        }
        return nil
    }

    /// Moves to the next page of the stream that holds anything, past the pages of others.
    private mutating func openNextPage() -> Bool {
        while let header = song.bytes(at: nextPage, count: 27), header.starts(with: Self.magic),
              let table = song.bytes(at: nextPage + 27, count: Int(header[26])) {
            let start = nextPage + 27 + table.count
            nextPage = start + table.reduce(0) { $0 + Int($1) }
            let serial = header[14..<18]
            if stream == nil { stream = serial }
            guard stream == serial, !table.isEmpty else { continue }
            segments = table[...]
            segmentStart = start
            return true
        }
        return false
    }
}
