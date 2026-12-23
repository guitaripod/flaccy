import Foundation

/// The dates and genres in the ID3v2 tag of an MP3, as whoever tagged it wrote them. Mirrors
/// `linux/shared/src/id3_details.rs`.
///
/// The readers Flaccy is built on each lose something here. AVFoundation keeps only the first genre of a list, and lofty turns
/// the date a video was put online (`20150612`) into `2015-06-12`, which then passes for the year of the music. So this one tag
/// is read by hand, all three versions of it. Offsets are 64 bits wide because a number is not on every watch.
struct ID3Details {

    /// Hands over up to `count` bytes from `offset` on, fewer only where the file ends.
    typealias Reader = (_ offset: UInt64, _ count: Int) -> [UInt8]

    private enum TagFlag {
        static let unsynchronised: UInt8 = 0x80
        static let extended: UInt8 = 0x40
    }

    /// One frame's name and where its content lies.
    private struct Frame {
        let name: String
        let flags: UInt8
        let start: UInt64
        let length: UInt64
    }

    private static let headerLength = 10

    /// Longer than any date or list of genres. A longer text is stepped over.
    private static let longestText: UInt64 = 64 * 1024

    /// The longest tag that is taken into memory at once, which only one written so that no byte of it looks like audio needs.
    private static let longestTag: UInt64 = 32 * 1024 * 1024

    /// How much text is kept of one tag. What says no more by then is no tag that a person wrote.
    private static let mostText: UInt64 = 1024 * 1024

    private static let mostFrames = 4_096

    private let version: UInt8
    private let flags: UInt8
    private let length: UInt64
    private let held: [UInt8]?
    private let read: Reader

    /// The tag at the start of the song at `url`, nil when the file does not open with one.
    init?(of url: URL) {
        guard let song = SongBytes(url) else { return nil }
        self.init { song.bytes(at: Int($0), upTo: $1) }
    }

    init?(_ read: @escaping Reader) {
        let header = read(0, Self.headerLength)
        guard header.count == Self.headerLength, header.starts(with: "ID3".utf8), (2...4).contains(header[3]) else { return nil }
        let length = Self.sevenBitNumber(header[6...9])
        let isStuffed = header[3] < 4 && header[5] & TagFlag.unsynchronised != 0
        held = isStuffed ? Self.resynchronised(read(UInt64(Self.headerLength), Int(min(length, Self.longestTag)))) : nil
        version = header[3]
        flags = header[5]
        self.length = held.map { UInt64($0.count) } ?? length
        self.read = read
    }

    /// Every text that may say something about a date or a genre, by the name of its frame or, for a frame a tagger named itself,
    /// by that name.
    var fields: [SongDetails.Field] {
        var fields: [SongDetails.Field] = []
        var room = Self.mostText
        var offset = lengthOfExtendedHeader
        for _ in 0..<Self.mostFrames {
            guard let frame = frame(at: offset) else { break }
            offset = frame.start + frame.length
            let isNamedByTagger = frame.name == "TXXX" || frame.name == "TXX"
            guard frame.length <= min(Self.longestText, room), isNamedByTagger || SongDetails.Meaning(of: frame.name) != nil,
                  var texts = content(of: frame).map(Self.texts(in:))?[...] else { continue }
            let name = isNamedByTagger ? texts.popFirst() ?? "" : frame.name
            guard SongDetails.Meaning(of: name) != nil else { continue }
            room -= frame.length
            fields += texts.map { SongDetails.Field(name: name, text: $0) }
        }
        return fields
    }

    /// The bytes from `offset` in the tag's body on, fewer where the tag ends.
    private func bytes(at offset: UInt64, count: UInt64) -> [UInt8] {
        guard offset < length else { return [] }
        let count = Int(min(count, length - offset))
        return held.map { Array($0[Int(offset)..<(Int(offset) + count)]) } ?? read(UInt64(Self.headerLength) + offset, count)
    }

    private var lengthOfExtendedHeader: UInt64 {
        guard version > 2, flags & TagFlag.extended != 0 else { return 0 }
        let size = bytes(at: 0, count: 4)[...]
        return version == 3 ? 4 + Self.number(size) : Self.sevenBitNumber(size)
    }

    /// The frame whose header stands at `offset`, nil where the frames end.
    private func frame(at offset: UInt64) -> Frame? {
        let (nameLength, headerLength) = version == 2 ? (3, 6) : (4, 10)
        let header = bytes(at: offset, count: UInt64(headerLength))
        guard header.count == headerLength, Self.isFrameName(header[..<nameLength]) else { return nil }
        let start = offset + UInt64(headerLength)
        let size = header[nameLength..<min(headerLength, 8)]
        return Frame(
            name: String(decoding: header[..<nameLength], as: UTF8.self),
            flags: version == 2 ? 0 : header[9],
            start: start,
            length: version == 4 ? lengthOfFrame(size, from: start) : Self.number(size)
        )
    }

    /// Version 2.4 writes a length in seven bits to a byte, which iTunes did not for years. The two differ from 128 bytes on, and
    /// only the right one leads to another frame or to the end.
    private func lengthOfFrame(_ size: ArraySlice<UInt8>, from start: UInt64) -> UInt64 {
        let written = Self.sevenBitNumber(size)
        let plain = Self.number(size)
        let isPlain = size.contains { $0 & 0x80 != 0 } || (written != plain && !isBoundary(start + written) && isBoundary(start + plain))
        return isPlain ? plain : written
    }

    /// Whether a frame may end at `offset`: the tag ends there, or padding or another frame begins.
    private func isBoundary(_ offset: UInt64) -> Bool {
        let next = bytes(at: offset, count: 4)
        return offset == length || next.first == 0 || (next.count == 4 && Self.isFrameName(next[...]))
    }

    /// The content of a frame without what its flags put around it, nil when it is compressed or encrypted.
    private func content(of frame: Frame) -> [UInt8]? {
        let isClosed: Bool, isGrouped: Bool, isStuffed: Bool, isMeasured: Bool
        switch version {
        case 3: (isClosed, isGrouped, isStuffed, isMeasured) = (frame.flags & 0xC0 != 0, frame.flags & 0x20 != 0, false, false)
        case 4: (isClosed, isGrouped, isStuffed, isMeasured) = (
            frame.flags & 0x0C != 0, frame.flags & 0x40 != 0,
            frame.flags & 0x02 != 0 || flags & TagFlag.unsynchronised != 0, frame.flags & 0x01 != 0
        )
        default: (isClosed, isGrouped, isStuffed, isMeasured) = (false, false, false, false)
        }
        guard !isClosed else { return nil }
        let content = Array(bytes(at: frame.start, count: frame.length).dropFirst((isGrouped ? 1 : 0) + (isMeasured ? 4 : 0)))
        return isStuffed ? Self.resynchronised(content) : content
    }

    private static func isFrameName(_ bytes: ArraySlice<UInt8>) -> Bool {
        bytes.allSatisfy { (0x41...0x5A).contains($0) || (0x30...0x39).contains($0) }
    }

    private static func number(_ bytes: ArraySlice<UInt8>) -> UInt64 {
        bytes.reduce(0) { $0 << 8 | UInt64($1) }
    }

    private static func sevenBitNumber(_ bytes: ArraySlice<UInt8>) -> UInt64 {
        bytes.reduce(0) { $0 << 7 | UInt64($1 & 0x7F) }
    }

    /// The bytes before a zero was put behind every 0xFF, which keeps a player from taking the tag for audio.
    private static func resynchronised(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var last: UInt8 = 0
        for byte in bytes {
            if byte != 0 || last != 0xFF { out.append(byte) }
            last = byte
        }
        return out
    }

    /// The texts of a frame, which stand a zero apart: its first byte says how they are written.
    private static func texts(in content: [UInt8]) -> [String] {
        let bytes = content.dropFirst()
        switch content.first {
        case 0: return bytes.split(separator: 0, omittingEmptySubsequences: false).map { String(String.UnicodeScalarView($0.map(Unicode.Scalar.init))) }
        case 1: return wideTexts(in: bytes, isBigEndian: false)
        case 2: return wideTexts(in: bytes, isBigEndian: true)
        case 3: return bytes.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        default: return []
        }
    }

    /// Texts in UTF-16. A mark in front of one says which byte of a letter comes first, for it and for those behind it that have
    /// none.
    private static func wideTexts(in bytes: ArraySlice<UInt8>, isBigEndian: Bool) -> [String] {
        var isBigEndian = isBigEndian
        var texts: [String] = []
        var letters: [UInt16] = []
        for start in stride(from: bytes.startIndex, to: bytes.endIndex - 1, by: 2) {
            let (first, second) = (UInt16(bytes[start]), UInt16(bytes[start + 1]))
            if letters.isEmpty, (first, second) == (0xFE, 0xFF) || (first, second) == (0xFF, 0xFE) {
                isBigEndian = first == 0xFE
                continue
            }
            let letter = isBigEndian ? first << 8 | second : second << 8 | first
            if letter != 0 {
                letters.append(letter)
            } else {
                texts.append(String(decoding: letters, as: UTF16.self))
                letters = []
            }
        }
        return texts + [String(decoding: letters, as: UTF16.self)]
    }
}
