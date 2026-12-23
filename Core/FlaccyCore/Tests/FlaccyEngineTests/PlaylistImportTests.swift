import FlaccyCore
import XCTest

@testable import FlaccyEngine

/// The same cases as the tests of `linux/library/src/playlist_import.rs`.
final class PlaylistImportTests: XCTestCase {

    private var directory: URL!
    private var db: DatabaseManager!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-playlist-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private static func song(_ title: String, _ path: String? = nil, seconds: Double = 200) -> PlaylistImport.Song {
        PlaylistImport.Song(
            path: path ?? "Ola Hest/Fjordlines/\(title).flac", title: title, artist: "Ola Hest", album: "Fjordlines", seconds: seconds
        )
    }

    private func list(
        _ lines: [String], named name: String = "Road Trip.m3u", in songs: [PlaylistImport.Song], from folder: String? = nil
    ) throws -> PlaylistImport.List {
        var reader = PlaylistImport(songs, root: "/home/ola/Music")
        return try XCTUnwrap(reader.list(in: Data(lines.joined(separator: "\n").utf8), named: name, from: folder))
    }

    private func songs(in playlist: Int64) throws -> [String] {
        try db.fetchPlaylistTracks(playlistId: playlist).map { URL(fileURLWithPath: $0.trackFileURL).deletingPathExtension().lastPathComponent }
    }

    private static let road = ["D:\\Fjordlines\\Northbound.mp3", "D:\\Fjordlines\\Ferry.mp3", "D:\\Fjordlines\\Slush.mp3", "D:\\Fjordlines\\Thaw.mp3"]

    func testAListBecomesAPlaylistOfTheSongsTheLibraryHas() throws {
        let list = try list(Self.road + [Self.road[0]], in: ["Ferry", "Northbound", "Thaw"].map { Self.song($0) })
        XCTAssertEqual(list.missing, ["Slush"])
        let saved = try XCTUnwrap(PlaylistImport.save(list, in: db))
        XCTAssertEqual(saved, PlaylistImport.Saved(id: saved.id, name: "Road Trip", added: 3))
        XCTAssertEqual(try songs(in: saved.id), ["Northbound", "Ferry", "Thaw"])
    }

    func testTheSameFileFillsItsPlaylistInOnceMoreOfItsMusicIsHere() throws {
        let first = try XCTUnwrap(PlaylistImport.save(list(Self.road, in: [Self.song("Ferry"), Self.song("Thaw")]), in: db))
        let all = ["Thaw", "Slush", "Northbound", "Ferry"].map { Self.song($0) }
        let second = try XCTUnwrap(PlaylistImport.save(list(Self.road, in: all), in: db))
        XCTAssertEqual(second, PlaylistImport.Saved(id: first.id, name: "Road Trip", added: 2))
        XCTAssertEqual(try songs(in: first.id), ["Northbound", "Ferry", "Slush", "Thaw"])
        XCTAssertEqual(try PlaylistImport.save(list(Self.road, in: all), in: db)?.added, 0)
        XCTAssertEqual(try songs(in: first.id), ["Northbound", "Ferry", "Slush", "Thaw"])
        XCTAssertEqual(try db.fetchAllPlaylists().count, 1)
    }

    func testAPlaylistOfOtherSongsKeepsItsNameAndTheListGetsANumber() throws {
        let own = try XCTUnwrap(db.createPlaylist(name: "road trip", trackFileURLs: ["Ola Hest/Fjordlines/Slush.flac", "Mine.flac"]).id)
        let some = [Self.song("Ferry")], all = ["Northbound", "Ferry", "Slush", "Thaw"].map { Self.song($0) }
        let first = try XCTUnwrap(PlaylistImport.save(list(Self.road, in: some), in: db))
        XCTAssertEqual(first.name, "Road Trip 2")
        XCTAssertEqual(try PlaylistImport.save(list(Self.road, in: all), in: db), PlaylistImport.Saved(id: first.id, name: "Road Trip 2", added: 3))
        try db.reorderPlaylist(playlistId: first.id, orderedEntryIDs: db.fetchPlaylistTracks(playlistId: first.id).compactMap(\.id).reversed())
        XCTAssertEqual(try PlaylistImport.save(list(Self.road, in: all), in: db)?.name, "Road Trip 3")
        XCTAssertEqual(try songs(in: own), ["Slush", "Mine"])
        XCTAssertEqual(try songs(in: first.id), ["Thaw", "Slush", "Ferry", "Northbound"])
    }

    func testAListOfMusicThatIsNotHereMakesNoPlaylist() throws {
        let list = try list(["#EXTM3U", "#PLAYLIST:Rain", "#EXTINF:180,Vera Holt - Puddles", "x.mp3", "#EXTINF:181,Vera Holt - Puddles", "y.mp3"], in: [Self.song("Ferry")])
        XCTAssertEqual(list, PlaylistImport.List(name: "Rain", found: [], missing: ["Vera Holt - Puddles"]))
        XCTAssertNil(try PlaylistImport.save(list, in: db))
        XCTAssertEqual(try db.fetchAllPlaylists().count, 0)
    }

    func testAFileThatNamesNoSongsIsNoList() {
        var reader = PlaylistImport([Self.song("Ferry")])
        XCTAssertNil(reader.list(in: Data(), named: "Empty.m3u"))
        XCTAssertNil(reader.list(in: Data("#EXTM3U\n".utf8), named: "Empty.m3u"))
        XCTAssertNil(reader.list(in: Data("<?xml version=\"1.0\"?><playlist/>".utf8), named: "Road.xspf"))
        XCTAssertNil(reader.list(in: Data([0xFF, 0xD8, 0xFF, 0x00]), named: "cover.jpg"))
    }

    func testAPathThatLeadsIntoTheLibraryFolderIsThatVeryFile() throws {
        let discs = ["Box/CD1/01.mp3", "Box/CD2/01.mp3", "Loose/01.mp3"].map { Self.song($0, $0) }
        for (path, folder, song) in [
            ("01.mp3", "/home/ola/Music/Box/CD2", "Box/CD2/01.mp3"), ("../Loose/./01.mp3", "/home/ola/Music/Box", "Loose/01.mp3"),
            ("/home/ola/Music/Box/CD1/01.mp3", "/tmp", "Box/CD1/01.mp3"), ("file:///home/ola/Music/Box/CD%31/01.mp3", nil, "Box/CD1/01.mp3"),
        ] as [(String, String?, String)] {
            XCTAssertEqual(try list([path], in: discs, from: folder).found, [song], path)
        }
        XCTAssertEqual(try list(["01.mp3"], in: discs, from: "/home/ola").missing, ["01"])
        XCTAssertEqual(try list(["01.mp3"], in: discs).missing, ["01"])
    }

    func testFlaccysOwnListOfServerSongsFindsThemByTheirAddress() throws {
        let there = [Self.song("Ferry", "remote://home/7"), Self.song("Ferry", "remote://home/8")]
        XCTAssertEqual(try list(["remote://home/8", "remote://home/7", "remote://home/9", "8"], in: there).found, ["remote://home/8", "remote://home/7"])
    }

    func testAnOldListIsReadInTheCodePageThatFindsItsSongs() throws {
        var reader = PlaylistImport([Self.song("Лодка"), Self.song("Причал")])
        let cyrillic = Data([0xCB, 0xEE, 0xE4, 0xEA, 0xE0]) + Data(".mp3\n".utf8) + Data([0xCF, 0xF0, 0xE8, 0xF7, 0xE0, 0xEB]) + Data(".mp3\nx.mp3".utf8)
        let list = try XCTUnwrap(reader.list(in: cyrillic, named: "Лето.m3u"))
        XCTAssertEqual(list.found, ["Ola Hest/Fjordlines/Лодка.flac", "Ola Hest/Fjordlines/Причал.flac"])
        XCTAssertEqual(list.missing, ["x"])
    }
}
