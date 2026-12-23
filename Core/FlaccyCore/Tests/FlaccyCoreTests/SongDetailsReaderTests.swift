import XCTest
@testable import FlaccyCore

/// Reads the year and the genres out of a file in each format the way a scan and the look at an older library do. The Linux
/// client reads the same files in `linux/library/src/song_details.rs`.
final class SongDetailsReaderTests: XCTestCase {

    /// AVFoundation hands over the first genre of a list in a WAV alone.
    private static let songs: [(name: String, year: String?, genre: String?)] = [
        ("two-genres.flac", "1973", "Rock; Pop"),
        ("small-letters.flac", "1959", "Jazz"),
        ("video.flac", nil, nil),
        ("song-details.opus", "1999", "Rock; Pop"),
        ("number-genre.m4a", "1992", "Rock"),
        ("original-date.m4a", "1971", "Soul"),
        ("id3-list.mp3", "1987", "Rock; Pop"),
        ("id3-video.mp3", nil, nil),
        ("id3v1-only.mp3", "1991", "Rock"),
        ("id3.wav", "1999", "Rock"),
    ]

    func testEveryFormatGivesUpItsYearAndGenres() async {
        for song in Self.songs where SongAsset.playsOgg || !song.name.hasSuffix(".opus") {
            let details = await AudioMetadataReader.details(of: fixture(song.name))
            XCTAssertEqual(details, SongDetails(year: song.year, genre: song.genre), song.name)
            let read = await AudioMetadataReader.read(from: fixture(song.name))
            XCTAssertEqual(read.details, details, song.name)
        }
    }

    func testAFileThatIsNoSongStatesNothing() async {
        let missing = await AudioMetadataReader.details(of: fixture("no-such-song.flac"))
        XCTAssertNil(missing)
        let source = await AudioMetadataReader.details(of: URL(fileURLWithPath: #filePath))
        XCTAssertNil(source)
    }

    private func fixture(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/SongDetails/\(name)")
    }
}
