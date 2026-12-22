import Foundation

/// The pictures inside a song file: which of several is the cover, in every format, and how to take them out of a FLAC or Ogg
/// file.
///
/// Each picture says what it is of by an ID3 number, and AVFoundation hands over a FLAC or Ogg picture only when that says
/// front cover. ffmpeg, and every converter built on it, writes "other" on the cover it carries over from an M4A, so an album
/// converted that way had a cover everywhere but in Flaccy.
///
/// Which one is the cover is mirrored in Rust as `linux/library/src/embedded_picture.rs`; both halves are pinned by tests
/// asserting the same answers. Rust reads the files through lofty.
public enum EmbeddedPicture {

    /// What the pictures Flaccy tells apart are of, by the ID3 number FLAC and Ogg use as well.
    public enum Kind {
        public static let other = 0
        public static let icon = 1
        public static let otherIcon = 2
        public static let frontCover = 3
        public static let backCover = 4
        public static let leaflet = 5
    }

    /// The formats whose pictures are read here.
    public static let fileExtensions: Set<String> = ["flac", "ogg", "oga", "opus"]

    private static let mostBlocks = 512

    /// The place among `kinds` of the picture that is the cover: the front cover, else one that says nothing in particular, then
    /// whatever else there is, the back of the case behind that and an icon last. The first in the file wins a tie.
    public static func cover(ofKinds kinds: [Int]) -> Int? {
        kinds.indices.min { rank(of: kinds[$0]) < rank(of: kinds[$1]) }
    }

    /// The cover inside the FLAC or Ogg file at `url`. Nil when it carries no picture and for every other format.
    public static func cover(in url: URL) -> Data? {
        let entries = entries(in: url)
        return cover(ofKinds: entries.map(\.kind)).flatMap { entries[$0].load() }
    }

    /// Every picture inside the FLAC or Ogg file at `url`, the best cover first. Empty for every other format.
    public static func all(in url: URL) -> [Data] {
        let entries = entries(in: url)
        return entries.indices.sorted { (rank(of: entries[$0].kind), $0) < (rank(of: entries[$1].kind), $1) }.compactMap { entries[$0].load() }
    }

    private static func rank(of kind: Int) -> Int {
        switch kind {
        case Kind.frontCover: 0
        case Kind.other: 1
        case Kind.backCover: 3
        case Kind.icon, Kind.otherIcon: 4
        default: 2
        }
    }

    /// A picture in the file, read only when it is the one that is wanted.
    private struct Entry {
        let kind: Int
        let load: () -> Data?
    }

    private static func entries(in url: URL) -> [Entry] {
        guard let song = SongBytes(url) else { return [] }
        let start = lengthOfID3Tag(in: song)
        guard let magic = song.bytes(at: start, count: 4) else { return [] }
        if magic == Array("fLaC".utf8) { return flacEntries(in: song, from: start + 4) }
        if magic == OggPackets.magic { return oggEntries(in: song, from: start) }
        return []
    }

    /// The bytes of an ID3v2 tag some taggers put in front of a FLAC file.
    private static func lengthOfID3Tag(in song: SongBytes) -> Int {
        guard let header = song.bytes(at: 0, count: 10), header.starts(with: Array("ID3".utf8)) else { return 0 }
        let size = header[6...9].reduce(0) { $0 << 7 | Int($1 & 0x7F) }
        let footer = header[5] & 0x10 != 0 ? 10 : 0
        return 10 + size + footer
    }

    private static func flacEntries(in song: SongBytes, from start: Int) -> [Entry] {
        var entries: [Entry] = []
        var offset = start
        for _ in 0..<mostBlocks {
            guard let header = song.bytes(at: offset, count: 4) else { break }
            let block = offset + 4
            let length = number(header[1...3])
            if header[0] & 0x7F == FlacBlock.picture, let kind = song.bytes(at: block, count: 4) {
                entries.append(Entry(kind: number(kind[...])) { song.bytes(at: block, count: length).flatMap(picture(inBlock:)) })
            }
            if header[0] & FlacBlock.last != 0 { break }
            offset = block + length
        }
        return entries
    }

    /// An Ogg file's second packet holds its comments, and a picture there is a FLAC picture block spelled in base64. FLAC inside
    /// Ogg keeps its own blocks, one to a packet, which are held until the cover among them is known. So the file is read no
    /// further once they are larger together than any picture may be.
    private static func oggEntries(in song: SongBytes, from start: Int) -> [Entry] {
        var packets = OggPackets(song: song, offset: start)
        guard let head = packets.next(), let comments = packets.next() else { return [] }
        guard head.starts(with: [0x7F] + Array("FLAC".utf8)) else {
            let openings = [[0x03] + Array("vorbis".utf8), Array("OpusTags".utf8)]
            return openings.first(where: comments.starts(with:)).map { entries(inComments: comments.dropFirst($0.count)) } ?? []
        }
        var entries: [Entry] = []
        var block = comments
        var held = 0
        for _ in 0..<mostBlocks {
            held += block.count
            guard block.count >= 4, held <= ArtworkLocalRules.maximumFileBytes else { break }
            switch block[0] & 0x7F {
            case FlacBlock.comments: entries += self.entries(inComments: block.dropFirst(4))
            case FlacBlock.picture: entries += entry(ofBlock: Array(block.dropFirst(4)))
            default: break
            }
            guard block[0] & FlacBlock.last == 0, let next = packets.next() else { break }
            block = next
        }
        return entries
    }

    private static func entries(inComments bytes: ArraySlice<UInt8>) -> [Entry] {
        var rest = bytes
        guard takeField(from: &rest, littleEndian: true) != nil, let count = takeNumber(from: &rest, littleEndian: true) else { return [] }
        var entries: [Entry] = []
        for _ in 0..<min(count, rest.count / 4) {
            guard let comment = takeField(from: &rest, littleEndian: true) else { break }
            guard let equals = comment.firstIndex(of: UInt8(ascii: "=")), comment.startIndex + 40 > equals else { continue }
            let value = { Data(base64Encoded: Data(comment[(equals + 1)...]), options: .ignoreUnknownCharacters) }
            switch String(decoding: comment[..<equals], as: UTF8.self).uppercased() {
            case "METADATA_BLOCK_PICTURE": entries += value().map { entry(ofBlock: Array($0)) } ?? []
            case "COVERART": entries.append(Entry(kind: Kind.other, load: value))
            default: break
            }
        }
        return entries
    }

    private static func entry(ofBlock block: [UInt8]) -> [Entry] {
        guard block.count >= 4 else { return [] }
        return [Entry(kind: number(block[..<4])) { picture(inBlock: block) }]
    }

    /// The bytes of the picture in a FLAC picture block: its kind, its media type and a description, four numbers about its size,
    /// then the picture. A media type of `-->` means that only a link is there.
    private static func picture(inBlock block: [UInt8]) -> Data? {
        var rest = block.dropFirst(4)
        guard let mediaType = takeField(from: &rest, littleEndian: false), !mediaType.elementsEqual("-->".utf8),
              takeField(from: &rest, littleEndian: false) != nil, rest.count >= 16 else { return nil }
        rest = rest.dropFirst(16)
        guard let picture = takeField(from: &rest, littleEndian: false), !picture.isEmpty else { return nil }
        return Data(picture)
    }

    /// Takes a length and as many bytes off the front of `bytes`.
    private static func takeField(from bytes: inout ArraySlice<UInt8>, littleEndian: Bool) -> ArraySlice<UInt8>? {
        guard let length = takeNumber(from: &bytes, littleEndian: littleEndian), length <= bytes.count else { return nil }
        defer { bytes = bytes.dropFirst(length) }
        return bytes.prefix(length)
    }

    private static func takeNumber(from bytes: inout ArraySlice<UInt8>, littleEndian: Bool) -> Int? {
        guard bytes.count >= 4 else { return nil }
        defer { bytes = bytes.dropFirst(4) }
        return littleEndian ? number(ArraySlice(bytes.prefix(4).reversed())) : number(bytes.prefix(4))
    }

    /// At most four bytes, the largest first. An Int of the watch holds only half of what they can say, and no length that large
    /// is one.
    private static func number(_ bytes: ArraySlice<UInt8>) -> Int {
        Int(clamping: bytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
    }
}

private enum FlacBlock {
    static let comments: UInt8 = 4
    static let picture: UInt8 = 6
    static let last: UInt8 = 0x80
}
