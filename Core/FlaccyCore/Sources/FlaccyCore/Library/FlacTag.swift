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

/// Reads and rewrites the VORBIS_COMMENT block of a FLAC file, leaving every other metadata block and the audio bytes
/// untouched. Only files that begin with the `fLaC` magic are accepted; a leading ID3v2 tag is refused as malformed.
///
/// Mirrored in Rust as `flac_tag` in `linux/shared/src/flac_tag.rs`; both halves are pinned by tests asserting the same
/// output bytes for the same fixtures.
public enum FlacTag {

    private static let flacMagic: [UInt8] = Array("fLaC".utf8)
    private static let id3Magic: [UInt8] = Array("ID3".utf8)
    private static let newVendor: [UInt8] = Array("Flaccy".utf8)

    /// Every comment as uppercase key to its values in file order. Empty when the data is not a well-formed FLAC
    /// file or holds no readable VORBIS_COMMENT block.
    public static func comments(in data: Data) -> [String: [String]] {
        let bytes = Array(data)
        guard let parsed = try? parseFlac(bytes),
              let block = parsed.blocks.first(where: { $0.type == 4 }),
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

    /// The file's bytes with `changes` applied to its VORBIS_COMMENT block. Each changed key loses every existing
    /// comment of that name, case-insensitively; a non-nil, non-empty value lands where the first removed occurrence
    /// was or, when the key was absent, after all existing comments in `FlacTagKey.allCases` order. A changed date
    /// reaches the file's other dates as well (`isAnotherDate`). A file without a VORBIS_COMMENT block gains one after
    /// its last metadata block, with vendor `Flaccy` and the last-block flag moved to it.
    public static func applying(_ changes: [FlacTagKey: String?], to data: Data) throws -> Data {
        let bytes = Array(data)
        let parsed = try parseFlac(bytes)
        for block in parsed.blocks where block.type == 4 {
            _ = try parseVorbisComment(block.payload)
        }
        guard let commentIndex = parsed.blocks.firstIndex(where: { $0.type == 4 }) else {
            return try addingCommentBlock(to: parsed, in: bytes, changes: changes)
        }
        let vorbis = try parseVorbisComment(parsed.blocks[commentIndex].payload)
        let merged = mergedComments(vorbis.comments, changes: changes)
        let payload = try encodeVorbisComment(vendor: vorbis.vendor, comments: merged)
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count - parsed.blocks[commentIndex].payload.count + payload.count)
        output.append(contentsOf: bytes[0..<4])
        for (index, block) in parsed.blocks.enumerated() {
            if index == commentIndex {
                appendBlockHeader(type: block.type, isLast: block.isLast, length: payload.count, to: &output)
                output.append(contentsOf: payload)
            } else {
                appendBlockHeader(type: block.type, isLast: block.isLast, length: block.payload.count, to: &output)
                output.append(contentsOf: block.payload)
            }
        }
        output.append(contentsOf: parsed.audio)
        return Data(output)
    }

    /// Rewrites the FLAC file at `url` with `changes` applied. The new bytes are written to a hidden temporary file in
    /// the same directory with the original POSIX permissions, then renamed over `url`, so a failure leaves the
    /// original file untouched. A non-FLAC or malformed file is refused before anything is written.
    public static func write(_ changes: [FlacTagKey: String?], to url: URL) throws {
        let original: Data
        let attributes: [FileAttributeKey: Any]
        do {
            original = try Data(contentsOf: url)
            attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        } catch {
            throw FlacTagError.unreadable
        }
        let updated = try applying(changes, to: original)
        let temporary = url.deletingLastPathComponent()
            .appendingPathComponent(".flaccy-tag-\(UUID().uuidString).tmp")
        do {
            try updated.write(to: temporary, options: [])
            if let permissions = attributes[.posixPermissions] {
                try FileManager.default.setAttributes(
                    [.posixPermissions: permissions], ofItemAtPath: temporary.path
                )
            }
            try moveIntoPlace(from: temporary, to: url)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw FlacTagError.unwritable
        }
    }

    private struct Block {
        let type: UInt8
        let isLast: Bool
        let payload: ArraySlice<UInt8>
    }

    private struct ParsedFlac {
        let blocks: [Block]
        let audio: ArraySlice<UInt8>
    }

    private struct VorbisComment {
        let vendor: [UInt8]
        let comments: [[UInt8]]
    }

    private static func addingCommentBlock(
        to parsed: ParsedFlac, in bytes: [UInt8], changes: [FlacTagKey: String?]
    ) throws -> Data {
        let added = FlacTagKey.allCases.compactMap { key -> [UInt8]? in
            guard let value = changes[key], let value, !value.isEmpty else { return nil }
            return Array("\(key.rawValue)=\(value)".utf8)
        }
        let payload = try encodeVorbisComment(vendor: newVendor, comments: added)
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count + payload.count + 4)
        output.append(contentsOf: bytes[0..<4])
        for block in parsed.blocks {
            appendBlockHeader(type: block.type, isLast: false, length: block.payload.count, to: &output)
            output.append(contentsOf: block.payload)
        }
        appendBlockHeader(type: 4, isLast: true, length: payload.count, to: &output)
        output.append(contentsOf: payload)
        output.append(contentsOf: parsed.audio)
        return Data(output)
    }

    private static func parseFlac(_ bytes: [UInt8]) throws -> ParsedFlac {
        if bytes.starts(with: id3Magic) { throw FlacTagError.malformed }
        guard bytes.starts(with: flacMagic) else { throw FlacTagError.notFlac }
        var blocks: [Block] = []
        var offset = 4
        while true {
            guard offset + 4 <= bytes.count else { throw FlacTagError.malformed }
            let header = bytes[offset]
            let isLast = header & 0x80 != 0
            let type = header & 0x7F
            let length = Int(bytes[offset + 1]) << 16 | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
            let start = offset + 4
            let end = start + length
            guard end <= bytes.count else { throw FlacTagError.malformed }
            blocks.append(Block(type: type, isLast: isLast, payload: bytes[start..<end]))
            offset = end
            if isLast { return ParsedFlac(blocks: blocks, audio: bytes[offset..<bytes.count]) }
        }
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
        guard payload.count <= 0xFF_FFFF else { throw FlacTagError.unwritable }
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
