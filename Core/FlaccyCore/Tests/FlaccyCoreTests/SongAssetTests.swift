import AVFoundation
import XCTest
@testable import FlaccyCore

/// Opens two songs of a second and a half in Ogg files, one in Vorbis and one in Opus, the way a scan does.
///
/// The simulator says that it plays Vorbis and has nothing that decodes it, so there only what Flaccy reads itself is asked of
/// that song. An iPad with iPadOS 27.3 reads and decodes both.
final class SongAssetTests: XCTestCase {

    func testOggIsASongExactlyWhereTheSystemDecodesIt() {
        for pathExtension in ["ogg", "oga", "opus"] {
            XCTAssertEqual(SongAsset.fileExtensions.contains(pathExtension), SongAsset.playsOgg, pathExtension)
        }
        XCTAssertTrue(SongAsset.fileExtensions.isSuperset(of: LibraryScanner.supportedExtensions))
        XCTAssertEqual(SongAsset.formatNames.filter { ["Ogg", "Opus"].contains($0) }.count, SongAsset.playsOgg ? 2 : 0)
    }

    func testVorbisAndOpusReadLikeAnyOtherSong() async throws {
        try XCTSkipUnless(SongAsset.playsOgg, "this system does not decode Ogg")
        for (name, codec, sampleRate) in Self.songs where Self.decodes(name) {
            let song = await AudioMetadataReader.read(from: fixture(name))
            XCTAssertEqual(song.title, "Älä unohda", name)
            XCTAssertEqual(song.artist, "Test Band feat. Guest", name)
            XCTAssertEqual(song.albumTitle, "Ogg Album", name)
            XCTAssertEqual(song.albumArtist, "Test Band", name)
            XCTAssertEqual(song.trackNumber, 3, name)
            XCTAssertEqual(song.duration, 1.5, accuracy: 0.02, name)
            XCTAssertEqual(song.codec, codec, name)
            XCTAssertEqual(song.sampleRate, sampleRate, name)
            XCTAssertEqual(song.channels, 1, name)
            XCTAssertEqual(song.artworkData?.count, 225, name)
        }
    }

    /// `AVAudioFile` opens no Vorbis on an iPhone, so what the song's quality is said to be comes from the file itself.
    func testTheFormatOfAnOggSongIsReadFromItsOwnHeader() {
        for (name, codec, sampleRate) in Self.songs {
            let format = AudioMetadataReader.readFormat(from: fixture(name))
            XCTAssertEqual(format.codec, codec, name)
            XCTAssertEqual(format.sampleRate, sampleRate, name)
            XCTAssertEqual(format.channels, 1, name)
            XCTAssertNil(format.bitDepth, name)
        }
    }

    func testAStretchOfAnOggSongIsDecodedTheWayThePlayerDoesIt() async throws {
        try XCTSkipUnless(SongAsset.playsOgg, "this system does not decode Ogg")
        for (name, _, sampleRate) in Self.songs where Self.decodes(name) {
            let stretch = try await SongStretch.decode(fixture(name), from: 0.5, seconds: 0.5)
            XCTAssertEqual(stretch.format.sampleRate, Double(sampleRate), name)
            XCTAssertEqual(Double(stretch.frameLength), Double(sampleRate) / 2, accuracy: 2, name)
            let samples = try XCTUnwrap(stretch.floatChannelData)[0]
            for tenth in 0..<10 {
                let frames = Int(stretch.frameLength) / 10
                let peak = (tenth * frames..<(tenth + 1) * frames).map { abs(samples[$0]) }.max() ?? 0
                XCTAssertEqual(peak, 0.13, accuracy: 0.02, "\(name) \(tenth)")
            }
        }
    }

    /// The FLAC file's one picture says it is something other than a cover, and the MP3 holds the back of the case before the
    /// front. AVFoundation keeps the first to itself and offers the others in the order they come.
    func testTheCoverIsFoundWhateverThePicturesSayAndWhateverTheirOrder() async throws {
        for (name, bytes) in [("other-picture.flac", 327), ("two-pictures.mp3", 287)] {
            let song = await AudioMetadataReader.read(from: fixture(name))
            XCTAssertEqual(song.albumTitle, "Paper Boats", name)
            XCTAssertEqual(song.artworkData?.count, bytes, name)
        }
    }

    private static let songs = [("small.ogg", "OGG", 22_050), ("small.opus", "OPUS", 48_000)]

    private static func decodes(_ name: String) -> Bool {
        #if targetEnvironment(simulator)
        return name != "small.ogg"
        #else
        return true
        #endif
    }

    private func fixture(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
    }
}
