import FlaccyCore
import Foundation
import Testing

/// Whole files rather than strings: an MP3 whose ID3 tag holds another code page's bytes under the Latin-1 flag, read
/// the way the library reads it. `LegacyTagTextTests` proves the repair on text; this proves that AVFoundation hands
/// the misread over byte for byte on the system the test runs on, which is what the repair stands on. It lives with
/// the app's tests so that it runs on a real device, the oldest supported iOS above all.
struct LegacyTagFileTests {

    private func page(_ encoding: CFStringEncodings) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue)))
    }

    /// One ID3v2.3 text frame flagged ISO-8859-1, whatever the bytes really are.
    private func frame(_ identifier: String, _ text: Data) -> Data {
        let size = UInt32(text.count + 1)
        var frame = Data(identifier.utf8)
        frame.append(contentsOf: [UInt8(size >> 24), UInt8(size >> 16 & 0xFF), UInt8(size >> 8 & 0xFF), UInt8(size & 0xFF)])
        frame.append(contentsOf: [0, 0, 0])
        frame.append(text)
        return frame
    }

    /// About a second of silent MPEG-1 Layer III frames (128 kbit/s, 44.1 kHz) behind an ID3v2.3 tag.
    private func song(title: String, artist: String, album: String, in encoding: String.Encoding) throws -> Data {
        let frames = try [("TIT2", title), ("TPE1", artist), ("TALB", album)].reduce(into: Data()) { tag, field in
            tag.append(frame(field.0, try #require(field.1.data(using: encoding))))
        }
        let size = frames.count
        var file = Data("ID3".utf8)
        file.append(contentsOf: [3, 0, 0])
        file.append(contentsOf: [UInt8(size >> 21 & 0x7F), UInt8(size >> 14 & 0x7F), UInt8(size >> 7 & 0x7F), UInt8(size & 0x7F)])
        file.append(frames)
        let silentFrame = Data([0xFF, 0xFB, 0x90, 0x00]) + Data(count: 413)
        for _ in 0..<40 { file.append(silentFrame) }
        return file
    }

    /// Writes the song to a file of its own, reads it the way the library does and removes it again.
    private func expectRead(
        title: String, artist: String, album: String, writtenIn encoding: String.Encoding,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("flaccy-legacy-tags-\(UUID().uuidString).mp3")
        try song(title: title, artist: artist, album: album, in: encoding).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let read = await AudioMetadataReader.read(from: url)
        #expect(read.title == title, sourceLocation: sourceLocation)
        #expect(read.artist == artist, sourceLocation: sourceLocation)
        #expect(read.albumTitle == album, sourceLocation: sourceLocation)
    }

    @Test func aSongTaggedInGBKReadsAsHanzi() async throws {
        try await expectRead(title: "青花瓷", artist: "周杰伦", album: "我很忙", writtenIn: page(.GB_18030_2000))
    }

    @Test func aSongTaggedInBig5ReadsAsHanzi() async throws {
        try await expectRead(title: "夜曲", artist: "周杰倫", album: "十一月的蕭邦", writtenIn: page(.big5))
    }

    @Test func aSongTaggedInShiftJISReadsAsJapanese() async throws {
        try await expectRead(title: "初恋", artist: "宇多田ヒカル", album: "First Love 初恋", writtenIn: .shiftJIS)
    }

    @Test func aSongTaggedInTheKoreanPageReadsAsHangul() async throws {
        try await expectRead(title: "좋은 날", artist: "아이유", album: "Real", writtenIn: page(.dosKorean))
    }

    @Test func aSongTaggedInWindowsCyrillicReadsAsCyrillic() async throws {
        try await expectRead(
            title: "Группа крови", artist: "Кино", album: "Звезда по имени Солнце", writtenIn: .windowsCP1251)
    }

    @Test func aSongTaggedInUTF8UnderTheLatinFlagReadsAsWritten() async throws {
        try await expectRead(title: "Jóga", artist: "Björk", album: "Homogenic 同質", writtenIn: .utf8)
    }

    @Test func aSongTaggedInRealLatin1StaysAsItIs() async throws {
        try await expectRead(title: "Señorita", artist: "Mötley Crüe", album: "Décadence à Paris", writtenIn: .isoLatin1)
    }
}
