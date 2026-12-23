import FlaccyCore
import Foundation
import XCTest

/// Replays `Fixtures/playlist-file-golden.json`, which `linux/shared` and `linux/library` replay too, so both clients read a
/// playlist file and find its songs alike.
final class PlaylistFileTests: XCTestCase {

    private struct Golden: Decodable {
        struct File: Decodable {
            let about: String
            let file: String
            let text: String?
            let base64: Data?
            let playlists: [Playlist]
        }

        struct Playlist: Decodable {
            let name: String
            let entries: [Entry]
        }

        struct Entry: Decodable {
            let entry: PlaylistFile.Entry

            init(from decoder: any Decoder) throws {
                var values = try decoder.unkeyedContainer()
                entry = PlaylistFile.Entry(
                    path: try values.decode(String.self), label: try values.decode(String?.self), seconds: try values.decode(Int?.self)
                )
            }
        }

        struct Song: Decodable {
            let song: PlaylistMatcher.Song

            init(from decoder: any Decoder) throws {
                var values = try decoder.unkeyedContainer()
                song = PlaylistMatcher.Song(
                    path: try values.decode(String?.self), title: try values.decode(String.self), artist: try values.decode(String.self),
                    album: try values.decode(String.self), seconds: try values.decode(Double.self)
                )
            }
        }

        struct Search: Decodable {
            let about: String
            let entries: [Entry]
            let songs: [Int?]
        }

        struct Names: Decodable {
            let about: String
            let entries: [Entry]
            let names: [String]
        }

        let files: [File]
        let library: [Song]
        let names: [Names]
        let searches: [Search]
    }

    private static func golden() throws -> Golden {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/playlist-file-golden.json")
        return try JSONDecoder().decode(Golden.self, from: Data(contentsOf: url))
    }

    func testEveryFileIsReadAsTheOtherPlayerMeantIt() throws {
        for file in try Self.golden().files {
            let data = file.base64 ?? Data((file.text ?? "").utf8)
            let read = PlaylistFile.readings(of: data, named: file.file)
            XCTAssertEqual(read, file.playlists.map { PlaylistFile(name: $0.name, entries: $0.entries.map(\.entry)) }, file.about)
        }
    }

    func testEverySongIsFoundWhereTheLibraryKeepsIt() throws {
        let golden = try Self.golden()
        var matcher = PlaylistMatcher(golden.library.map(\.song))
        for search in golden.searches {
            XCTAssertEqual(matcher.songs(for: search.entries.map(\.entry)), search.songs, search.about)
        }
    }

    func testASongTheLibraryLacksIsCalledByItsLabelOrItsFile() throws {
        for list in try Self.golden().names {
            XCTAssertEqual(PlaylistFile.shownNames(of: list.entries.map(\.entry)), list.names, list.about)
        }
    }

    func testAFileTooLargeToBeAListIsNotRead() {
        let line = Data("a/1.flac\n".utf8)
        let longest = Data(repeating: UInt8(ascii: "a"), count: PlaylistFile.largestFile - line.count) + line
        XCTAssertEqual(PlaylistFile.readings(of: longest, named: "x.m3u").count, 1)
        XCTAssertEqual(PlaylistFile.readings(of: longest + Data([UInt8(ascii: "b")]), named: "x.m3u").count, 0)
    }

    func testALongListIsMatchedAgainstALargeLibraryQuickly() {
        let songs = (0..<30_000).map { index in
            PlaylistMatcher.Song(
                path: "Artist \(index % 1_500)/Album \(index % 3_000)/\(index % 12 + 1) - Song \(index).flac", title: "Song \(index)",
                artist: "Artist \(index % 1_500)", album: "Album \(index % 3_000)", seconds: Double(120 + index % 240)
            )
        }
        let entries = (0..<3_000).map { index -> PlaylistFile.Entry in
            let song = songs[index * 7]
            let label = "\(song.artist) - \(song.title)"
            switch index % 3 {
            case 0: return PlaylistFile.Entry(path: "D:\\Music\\\(song.path ?? "")", label: label, seconds: Int(song.seconds))
            case 1: return PlaylistFile.Entry(path: "https://music.example/\(index)", label: label, seconds: Int(song.seconds))
            default: return PlaylistFile.Entry(path: "https://music.example/\(index)", label: "\(song.artist) - Missing \(index)")
            }
        }
        let start = ContinuousClock.now
        var matcher = PlaylistMatcher(songs)
        let found = matcher.songs(for: entries)
        let took = ContinuousClock.now - start
        XCTAssertEqual(found.compactMap { $0 }.count, 2_000)
        XCTAssertLessThan(took, .seconds(20), "took \(took)")
    }
}
