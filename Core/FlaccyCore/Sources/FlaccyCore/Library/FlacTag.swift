import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// The FLAC Vorbis-comment fields Get Info edits, named as Vorbis comments write them.
///
/// Mirrored in Rust as `flac_tag::FlacTagKey` in `linux/shared/src/flac_tag.rs`.
public enum FlacTagKey: String, CaseIterable, Sendable {
    case title = "TITLE"
    case artist = "ARTIST"
    case album = "ALBUM"
    case albumArtist = "ALBUMARTIST"
    case trackNumber = "TRACKNUMBER"
    case discNumber = "DISCNUMBER"
    case date = "DATE"
    case genre = "GENRE"
}

/// Why a FLAC file's tags could not be read or rewritten.
public enum FlacTagError: Error, Equatable, Sendable {
    case notFlac
    case malformed
    case unreadable
    case unwritable
}

/// Reads and rewrites the VORBIS_COMMENT block of a FLAC file. The file's padding takes up the difference, so the audio
/// stays where it is and only what stands before it is written; every other block and the audio bytes are left as they
/// were. Only files that begin with the `fLaC` magic are accepted; a leading ID3v2 tag is refused as malformed.
///
/// Mirrored in Rust as `flac_tag` in `linux/shared/src/flac_tag.rs`; both halves are pinned by tests asserting the same
/// output bytes for the same fixtures.
public enum FlacTag {

    private static let flacMagic: [UInt8] = Array("fLaC".utf8)
    private static let id3Magic: [UInt8] = Array("ID3".utf8)
    private static let newVendor: [UInt8] = Array("Flaccy".utf8)
    private static let paddingType: UInt8 = 1
    private static let commentType: UInt8 = 4
    private static let longestBlock = 0xFF_FFFF

    /// The padding a file gets when its audio had to move, as much as the `flac` encoder leaves, so that the next change
    /// fits before it.
    private static let spareRoom = 8192

    /// How much of the audio is carried over at a time.
    private static let stretch = 1 << 20

    /// Every comment as uppercase key to its values in file order. Empty when the data is not a well-formed FLAC
    /// file or holds no readable VORBIS_COMMENT block.
    public static func comments(in data: Data) -> [String: [String]] {
        guard let block = try? parseBlocks(Array(data)).first(where: { $0.type == commentType }),
              let vorbis = try? parseVorbisComment(block.payload) else {
            return [:]
        }
        var result: [String: [String]] = [:]
        for comment in vorbis.comments {
            guard let (key, value) = splitComment(comment),
                  let name = String(bytes: uppercaseASCII(key), encoding: .utf8),
                  let text = String(bytes: value, encoding: .utf8) else { continue }
            result[name, default: []].append(text)
        }
        return result
    }

    /// The comments of the song at `url`, read without its audio. Empty when it is not a well-formed FLAC file or has none.
    public static func comments(of url: URL) -> [String: [String]] {
        guard let song = try? FileHandle(forReadingFrom: url) else { return [:] }
        defer { try? song.close() }
        return (try? readHead(of: song)).map { comments(in: Data($0)) } ?? [:]
    }

    /// Rewrites the tags of the FLAC file at `url` with `changes` applied, and leaves a file alone that says all of it
    /// already. The song is put together in a hidden temporary file in the same directory with the original POSIX
    /// permissions, then renamed over `url`, so a failure leaves the original file untouched. A non-FLAC or malformed
    /// file is refused before anything is written.
    public static func write(_ changes: [FlacTagKey: String?], to url: URL) throws {
        try rewrite(changes, to: url, spare: spareRoom)
    }

    static func rewrite(_ changes: [FlacTagKey: String?], to url: URL, spare: Int) throws {
        let path = url.resolvingSymlinksInPath()
        guard let song = try? FileHandle(forReadingFrom: path),
              let attributes = try? FileManager.default.attributesOfItem(atPath: path.path) else {
            throw FlacTagError.unreadable
        }
        defer { try? song.close() }
        let oldHead = try readHead(of: song)
        guard let head = try changedHead(oldHead, changes: changes, spare: spare) else { return }
        guard attributes[.immutable] as? Bool != true else { throw FlacTagError.unwritable }
        let temporary = url.deletingLastPathComponent()
            .appendingPathComponent(".flaccy-tag-\(UUID().uuidString).tmp")
        do {
            if head.count == oldHead.count {
                try FileManager.default.copyItem(at: path, to: temporary)
                try replace(oldHead, with: head, in: temporary)
            } else {
                try write(head, andAudioOf: song, from: oldHead.count, to: temporary)
                keepFinderDetails(of: path, on: temporary)
            }
            if let permissions = attributes[.posixPermissions] {
                try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: temporary.path)
            }
            try moveIntoPlace(from: temporary, to: url)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw FlacTagError.unwritable
        }
    }

    /// Writes a head as long as the old one over the start of a song's copy. On APFS the two files share the audio, so the
    /// head is all that is written. A copy that starts otherwise is of a file somebody has replaced since, and is refused.
    private static func replace(_ oldHead: [UInt8], with head: [UInt8], in copy: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
        let file = try FileHandle(forUpdating: copy)
        defer { try? file.close() }
        guard try readHead(of: file) == oldHead else { throw FlacTagError.unwritable }
        try file.seek(toOffset: 0)
        try file.write(contentsOf: head)
        try file.synchronize()
    }

    /// Writes a head of another length and the song's audio behind it, a stretch at a time: a file can be a gigabyte.
    private static func write(_ head: [UInt8], andAudioOf song: FileHandle, from start: Int, to temporary: URL) throws {
        try Data(head).write(to: temporary, options: .withoutOverwriting)
        let file = try FileHandle(forWritingTo: temporary)
        defer { try? file.close() }
        try song.seek(toOffset: UInt64(start))
        try file.seekToEnd()
        while try carryStretch(from: song, to: file) {}
        try file.synchronize()
    }

    /// Carries the next stretch of audio over and says whether there was one.
    private static func carryStretch(from song: FileHandle, to file: FileHandle) throws -> Bool {
        func carry() throws -> Bool {
            guard let audio = try song.read(upToCount: stretch), !audio.isEmpty else { return false }
            try file.write(contentsOf: audio)
            return true
        }
        #if canImport(Darwin)
        return try autoreleasepool(invoking: carry)
        #else
        return try carry()
        #endif
    }

    /// Takes the tags and comments somebody gave a song in the Finder over to the file that replaces it.
    private static func keepFinderDetails(of song: URL, on temporary: URL) {
        #if canImport(Darwin)
        _ = copyfile(song.path, temporary.path, nil, copyfile_flags_t(COPYFILE_XATTR))
        #endif
    }

    /// Reads a song's head, everything before its audio, a block at a time.
    private static func readHead(of song: FileHandle) throws -> [UInt8] {
        var head: [UInt8] = []
        func readOn(_ count: Int) throws -> Bool {
            guard count > 0 else { return true }
            guard let bytes = try? song.read(upToCount: count) ?? Data() else { throw FlacTagError.unreadable }
            head.append(contentsOf: bytes)
            return bytes.count == count
        }
        _ = try readOn(flacMagic.count)
        if head.starts(with: id3Magic) { throw FlacTagError.malformed }
        guard head == flacMagic else { throw FlacTagError.notFlac }
        while true {
            let start = head.count
            guard try readOn(4), try readOn(payloadLength(head[start...])) else { throw FlacTagError.malformed }
            if head[start] & 0x80 != 0 { return head }
        }
    }

    /// `head` with `changes` applied to its VORBIS_COMMENT block, or nil when it says all of it already. Each changed key
    /// loses every existing comment of that name, case-insensitively; a non-nil, non-empty value lands where the first
    /// removed occurrence was or, when the key was absent, after all existing comments in `FlacTagKey.allCases` order. A
    /// changed date reaches the file's other dates as well (`isAnotherDate`). A file without a VORBIS_COMMENT block gains
    /// one after its other blocks, with vendor `Flaccy`. The padding becomes one block at the end, as long as it takes to
    /// keep the head's length; a change that needs more room than there is moves the audio and leaves `spare` bytes
    /// before it.
    private static func changedHead(_ head: [UInt8], changes: [FlacTagKey: String?], spare: Int) throws -> [UInt8]? {
        let blocks = try parseBlocks(head)
        let tagged = try blocks.filter { $0.type == commentType }.map { try parseVorbisComment($0.payload) }
        let existing = tagged.first ?? VorbisComment(vendor: newVendor, comments: [])
        let merged = mergedComments(existing.comments, changes: changes)
        guard merged != existing.comments else { return nil }
        let comment = Block(
            type: commentType, payload: try encodeVorbisComment(vendor: existing.vendor, comments: merged)[...]
        )
        var kept = blocks.filter { $0.type != paddingType }
        if let index = kept.firstIndex(where: { $0.type == commentType }) {
            kept[index] = comment
        } else {
            kept.append(comment)
        }
        let room = head.count - flacMagic.count - kept.reduce(0) { $0 + 4 + $1.payload.count }
        if room != 0 {
            let length = (4...4 + longestBlock).contains(room) ? room - 4 : spare
            kept.append(Block(type: paddingType, payload: [UInt8](repeating: 0, count: length)[...]))
        }
        var output = flacMagic
        output.reserveCapacity(head.count + spare)
        for (index, block) in kept.enumerated() {
            appendBlockHeader(
                type: block.type, isLast: index == kept.count - 1, length: block.payload.count, to: &output
            )
            output.append(contentsOf: block.payload)
        }
        return output
    }

    private struct Block {
        let type: UInt8
        let payload: ArraySlice<UInt8>
    }

    private struct VorbisComment {
        let vendor: [UInt8]
        let comments: [[UInt8]]
    }

    /// The metadata blocks of a FLAC file, whose audio may follow them or not.
    private static func parseBlocks(_ bytes: [UInt8]) throws -> [Block] {
        if bytes.starts(with: id3Magic) { throw FlacTagError.malformed }
        guard bytes.starts(with: flacMagic) else { throw FlacTagError.notFlac }
        var blocks: [Block] = []
        var offset = flacMagic.count
        while true {
            guard offset + 4 <= bytes.count else { throw FlacTagError.malformed }
            let start = offset + 4
            let end = start + payloadLength(bytes[offset...])
            guard end <= bytes.count else { throw FlacTagError.malformed }
            blocks.append(Block(type: bytes[offset] & 0x7F, payload: bytes[start..<end]))
            if bytes[offset] & 0x80 != 0 { return blocks }
            offset = end
        }
    }

    /// The length the four-byte header at the start of `bytes` gives its block.
    private static func payloadLength(_ bytes: ArraySlice<UInt8>) -> Int {
        let first = bytes.startIndex
        return Int(bytes[first + 1]) << 16 | Int(bytes[first + 2]) << 8 | Int(bytes[first + 3])
    }

    private static func parseVorbisComment(_ payload: ArraySlice<UInt8>) throws -> VorbisComment {
        let bytes = Array(payload)
        var cursor = 0
        func readLength() throws -> Int {
            guard bytes.count - cursor >= 4 else { throw FlacTagError.malformed }
            let value = UInt32(bytes[cursor])
                | UInt32(bytes[cursor + 1]) << 8
                | UInt32(bytes[cursor + 2]) << 16
                | UInt32(bytes[cursor + 3]) << 24
            cursor += 4
            return Int(value)
        }
        func readBytes(_ length: Int) throws -> [UInt8] {
            guard bytes.count - cursor >= length else { throw FlacTagError.malformed }
            defer { cursor += length }
            return Array(bytes[cursor..<(cursor + length)])
        }
        let vendorLength = try readLength()
        let vendor = try readBytes(vendorLength)
        let count = try readLength()
        guard count <= (bytes.count - cursor) / 4 else { throw FlacTagError.malformed }
        var comments: [[UInt8]] = []
        comments.reserveCapacity(count)
        for _ in 0..<count {
            let length = try readLength()
            comments.append(try readBytes(length))
        }
        guard cursor == bytes.count else { throw FlacTagError.malformed }
        return VorbisComment(vendor: vendor, comments: comments)
    }

    private static func splitComment(_ comment: [UInt8]) -> (key: [UInt8], value: [UInt8])? {
        guard let separator = comment.firstIndex(of: 0x3D), separator > comment.startIndex else { return nil }
        return (Array(comment[..<separator]), Array(comment[(separator + 1)...]))
    }

    private static func uppercaseASCII(_ bytes: [UInt8]) -> [UInt8] {
        bytes.map { byte in byte >= 0x61 && byte <= 0x7A ? byte - 0x20 : byte }
    }

    /// Whether a comment with this name states a year that a change of the date to `year` leaves wrong. A year stands in
    /// more than one field: the original date, which every client believes first (`SongDetails`), the date, and the year
    /// or the release date some taggers add. So a changed date goes into the original ones too, and a cleared one takes
    /// them all away. Another device that reads the file would otherwise go on with the old year.
    private static func isAnotherDate(_ name: [UInt8], after year: String?) -> Bool {
        switch SongDetails.Meaning(of: String(decoding: name, as: UTF8.self)) {
        case .originalDate: true
        case .date, .year, .releaseDate: year?.isEmpty ?? true
        case .genre, nil: false
        }
    }

    private static func mergedComments(_ comments: [[UInt8]], changes: [FlacTagKey: String?]) -> [[UInt8]] {
        var changedKeys: Set<[UInt8]> = []
        var replacements: [[UInt8]: [UInt8]] = [:]
        func change(_ upper: [UInt8], to value: String?) {
            changedKeys.insert(upper)
            if let value, !value.isEmpty { replacements[upper] = upper + Array("=\(value)".utf8) }
        }
        for key in FlacTagKey.allCases {
            if let value = changes[key] { change(Array(key.rawValue.utf8), to: value) }
        }
        if let year = changes[.date] {
            let names = comments.compactMap { splitComment($0).map { uppercaseASCII($0.key) } }
            for name in names where isAnotherDate(name, after: year) { change(name, to: year) }
        }
        var firstOccurrence: [[UInt8]: Int] = [:]
        for (index, comment) in comments.enumerated() {
            guard let (key, _) = splitComment(comment) else { continue }
            let upper = uppercaseASCII(key)
            if changedKeys.contains(upper), firstOccurrence[upper] == nil {
                firstOccurrence[upper] = index
            }
        }
        var result: [[UInt8]] = []
        result.reserveCapacity(comments.count + changedKeys.count)
        var emitted: Set<[UInt8]> = []
        for (index, comment) in comments.enumerated() {
            guard let (key, _) = splitComment(comment) else {
                result.append(comment)
                continue
            }
            let upper = uppercaseASCII(key)
            guard changedKeys.contains(upper) else {
                result.append(comment)
                continue
            }
            guard firstOccurrence[upper] == index, let replacement = replacements[upper] else { continue }
            result.append(replacement)
            emitted.insert(upper)
        }
        for key in FlacTagKey.allCases {
            let upper = Array(key.rawValue.utf8)
            guard changedKeys.contains(upper), !emitted.contains(upper),
                  let replacement = replacements[upper] else { continue }
            result.append(replacement)
        }
        return result
    }

    private static func encodeVorbisComment(vendor: [UInt8], comments: [[UInt8]]) throws -> [UInt8] {
        guard let vendorLength = UInt32(exactly: vendor.count),
              let commentCount = UInt32(exactly: comments.count) else {
            throw FlacTagError.unwritable
        }
        let extra = comments.reduce(0) { $0 + 4 + $1.count }
        var payload: [UInt8] = []
        payload.reserveCapacity(8 + vendor.count + extra)
        appendLittleEndian(vendorLength, to: &payload)
        payload.append(contentsOf: vendor)
        appendLittleEndian(commentCount, to: &payload)
        for comment in comments {
            guard let length = UInt32(exactly: comment.count) else { throw FlacTagError.unwritable }
            appendLittleEndian(length, to: &payload)
            payload.append(contentsOf: comment)
        }
        guard payload.count <= longestBlock else { throw FlacTagError.unwritable }
        return payload
    }

    private static func appendBlockHeader(type: UInt8, isLast: Bool, length: Int, to output: inout [UInt8]) {
        output.append((isLast ? 0x80 : 0) | (type & 0x7F))
        output.append(UInt8((length >> 16) & 0xFF))
        output.append(UInt8((length >> 8) & 0xFF))
        output.append(UInt8(length & 0xFF))
    }

    private static func appendLittleEndian(_ value: UInt32, to output: inout [UInt8]) {
        output.append(UInt8(value & 0xFF))
        output.append(UInt8((value >> 8) & 0xFF))
        output.append(UInt8((value >> 16) & 0xFF))
        output.append(UInt8((value >> 24) & 0xFF))
    }

    private static func moveIntoPlace(from temporary: URL, to destination: URL) throws {
        let status = temporary.withUnsafeFileSystemRepresentation { source in
            destination.withUnsafeFileSystemRepresentation { target in
                guard let source, let target else { return Int32(-1) }
                return rename(source, target)
            }
        }
        guard status == 0 else { throw FlacTagError.unwritable }
    }
}
