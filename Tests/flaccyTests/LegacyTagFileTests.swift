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

    /// Writes the song to a file of its own, reads it the way the library does and removes it again.
    private func expectRead(
        title: String, artist: String, album: String, genre: String? = nil, writtenIn encoding: String.Encoding,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("flaccy-legacy-tags-\(UUID().uuidString).mp3")
        let names = [("TIT2", title), ("TPE1", artist), ("TALB", album)]
        try TaggedSong.mp3(names + (genre.map { [("TCON", $0)] } ?? []), in: encoding).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let read = await AudioMetadataReader.read(from: url)
        #expect(read.title == title, sourceLocation: sourceLocation)
        #expect(read.artist == artist, sourceLocation: sourceLocation)
        #expect(read.albumTitle == album, sourceLocation: sourceLocation)
        #expect(read.details?.genre == genre, sourceLocation: sourceLocation)
        #expect(await AudioMetadataReader.details(of: url)?.genre == genre, sourceLocation: sourceLocation)
    }

    @Test func aSongTaggedInGBKReadsAsHanzi() async throws {
        try await expectRead(title: "青花瓷", artist: "周杰伦", album: "我很忙", genre: "流行", writtenIn: page(.GB_18030_2000))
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
            title: "Группа крови", artist: "Кино", album: "Звезда по имени Солнце", genre: "Русский рок", writtenIn: .windowsCP1251)
    }

    @Test func aSongTaggedInUTF8UnderTheLatinFlagReadsAsWritten() async throws {
        try await expectRead(title: "Jóga", artist: "Björk", album: "Homogenic 同質", writtenIn: .utf8)
    }

    @Test func aSongTaggedInRealLatin1StaysAsItIs() async throws {
        try await expectRead(title: "Señorita", artist: "Mötley Crüe", album: "Décadence à Paris", writtenIn: .isoLatin1)
    }
}
