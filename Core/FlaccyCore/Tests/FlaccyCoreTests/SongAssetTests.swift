import AVFoundation
import XCTest
@testable import FlaccyCore

/// Opens two songs of a second and a half in Ogg files, one in Vorbis and one in Opus, the way a scan does.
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
        for (name, codec, sampleRate) in [("small.ogg", "OGG", 22_050), ("small.opus", "OPUS", 48_000)] {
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

    /// The FLAC file's one picture says it is something other than a cover, and the MP3 holds the back of the case before the
    /// front. AVFoundation keeps the first to itself and offers the others in the order they come.
    func testTheCoverIsFoundWhateverThePicturesSayAndWhateverTheirOrder() async throws {
        for (name, bytes) in [("other-picture.flac", 327), ("two-pictures.mp3", 287)] {
            let song = await AudioMetadataReader.read(from: fixture(name))
            XCTAssertEqual(song.albumTitle, "Paper Boats", name)
            XCTAssertEqual(song.artworkData?.count, bytes, name)
        }
    }

    private func fixture(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
    }
}
