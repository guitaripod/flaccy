import XCTest
@testable import FlaccyCore

final class WatchCatalogTests: XCTestCase {

    private func item(_ path: String, title: String = "Tagged", trackNumber: Int = 3) -> MediaItem {
        MediaItem(
            relativePath: path, title: title, artist: "Tag Artist", albumTitle: "Tag Album", albumArtist: "Tag Credit",
            trackNumber: trackNumber, duration: 200, artworkData: Data([1, 2])
        )
    }

    func testThePhonesDetailsShowOverTheFilesTagsMatchedByStemWhateverTheExtension() {
        let catalog = WatchCatalog(details: [
            "Band/Album/01 Song": .init(title: "Edited", artist: "Band", album: "Renamed", albumArtist: nil, trackNumber: 7),
        ])
        let items = [item("Band/Album/01 Song.m4a"), item("Band/Album/02 Other.flac", title: "Untouched")]

        let shown = catalog.applyingDetails(to: items)

        XCTAssertEqual(shown[0].title, "Edited")
        XCTAssertEqual(shown[0].artist, "Band")
        XCTAssertEqual(shown[0].albumTitle, "Renamed")
        XCTAssertEqual(shown[0].albumArtist, "Tag Credit")
        XCTAssertEqual(shown[0].trackNumber, 7)
        XCTAssertEqual(shown[0].duration, 200)
        XCTAssertEqual(shown[0].artworkData, Data([1, 2]))
        XCTAssertEqual(shown[0].relativePath, "Band/Album/01 Song.m4a")
        XCTAssertEqual(shown[1].title, "Untouched")
    }

    func testBlankDetailsNeverWipeWhatTheFileSays() {
        let catalog = WatchCatalog(details: ["a": .init(title: "", artist: "", album: "", albumArtist: "", trackNumber: 0)])

        let shown = catalog.applyingDetails(to: [item("a.flac")])[0]

        XCTAssertEqual(shown.title, "Tagged")
        XCTAssertEqual(shown.albumTitle, "Tag Album")
        XCTAssertEqual(shown.albumArtist, "Tag Credit")
        XCTAssertEqual(shown.trackNumber, 3)
    }

    func testLevelsAreKeptClampedAndOnlyWhenTheyChangeSomething() {
        let catalog = WatchCatalog(levels: ["a": -45, "b": 0, "c": 400])

        XCTAssertEqual(catalog.level(forPath: "a.m4a"), -45)
        XCTAssertEqual(catalog.level(forPath: "b.flac"), 0)
        XCTAssertEqual(catalog.level(forPath: "c.flac"), SongGain.maxTenths)
        XCTAssertEqual(catalog.level(forPath: "missing.flac"), 0)
        XCTAssertNil(catalog.levels["b"])
    }

    func testAPlayerThatCanOnlyTurnDownLowersExactlyAndLeavesARaisedSongAlone() {
        XCTAssertEqual(WatchCatalog.attenuation(tenths: 0), 1)
        XCTAssertEqual(WatchCatalog.attenuation(tenths: 60), 1)
        XCTAssertEqual(WatchCatalog.attenuation(tenths: -60), Float(pow(10, -0.3)), accuracy: 1e-6)
        XCTAssertEqual(WatchCatalog.attenuation(tenths: -200), WatchCatalog.attenuation(tenths: -SongGain.maxTenths))
    }

    func testPlaylistsShowOnlyTheSongsOnTheWatchInTheirOwnOrder() {
        let catalog = WatchCatalog(playlists: [
            .init(id: "p1", name: "Road", isSmart: false, stems: ["c", "a", "gone"]),
            .init(id: "s2", name: "Loved", isSmart: true, stems: ["gone"]),
            .init(id: "s3", name: "Empty", isSmart: true, stems: []),
        ])
        let items = [item("a.flac"), item("b.flac"), item("c.m4a")]

        let resolved = catalog.resolvedPlaylists(in: items)

        XCTAssertEqual(catalog.playlists.map(\.id), ["p1", "s2"])
        XCTAssertEqual(resolved.map(\.playlist.id), ["p1"])
        XCTAssertEqual(resolved[0].items.map(\.relativePath), ["c.m4a", "a.flac"])
    }

    func testTheSameCatalogIsAlwaysTheSameBytesAndReadsBack() {
        let catalog = WatchCatalog(
            details: ["x/y": .init(title: "T", artist: "A", album: "Al", albumArtist: "C", trackNumber: 1), "b": .init(title: "B", artist: "A", album: "Al", albumArtist: nil, trackNumber: 2)],
            levels: ["x/y": -12, "b": 30],
            playlists: [.init(id: "s1", name: "Mix", isSmart: true, stems: ["b", "x/y"])]
        )

        XCTAssertEqual(catalog.encoded(), WatchCatalog.decoded(catalog.encoded())?.encoded())
        XCTAssertEqual(WatchCatalog.decoded(catalog.encoded()), catalog)
        XCTAssertNil(WatchCatalog.decoded(Data("not json".utf8)))
        XCTAssertEqual(WatchCatalog.digest(of: catalog.encoded()), WatchCatalog.digest(of: WatchCatalog.decoded(catalog.encoded())!.encoded()))
        XCTAssertEqual(WatchCatalog.digest(of: catalog.encoded()).count, 24)
        XCTAssertNotEqual(WatchCatalog.digest(of: catalog.encoded()), WatchCatalog.digest(of: WatchCatalog.empty.encoded()))
    }

    func testASongsTimesReachTheWatchByStemAndAnOlderCatalogStillReads() throws {
        let catalog = WatchCatalog(
            details: ["Band/Song": .init(title: "Song", artist: "Band", album: "A", albumArtist: nil, trackNumber: 1)],
            times: [
                "Band/Song": SongTimes(startMs: 12_000, stopMs: 36_000),
                "Band/Whole": SongTimes(),
                "Band/Broken": SongTimes(startMs: 5_000, stopMs: 5_500),
            ]
        )

        XCTAssertEqual(catalog.times(forPath: "Band/Song.m4a"), SongTimes(startMs: 12_000, stopMs: 36_000))
        XCTAssertTrue(catalog.times(forPath: "Band/Whole.m4a").isEmpty)
        XCTAssertTrue(catalog.times(forPath: "Band/Broken.m4a").isEmpty)
        XCTAssertEqual(catalog.times.count, 1)
        XCTAssertEqual(WatchCatalog.decoded(catalog.encoded()), catalog)

        let older = Data(#"{"details":{"a":{"title":"T","artist":"A","album":"Al","trackNumber":1}},"levels":{"a":-5},"playlists":[]}"#.utf8)
        let read = try XCTUnwrap(WatchCatalog.decoded(older))
        XCTAssertEqual(read.level(forPath: "a.flac"), -5)
        XCTAssertTrue(read.times.isEmpty)
        XCTAssertNil(read.genre(forPath: "a.flac"))
    }

    func testASongsAlbumGenreReachesTheWatchAndABlankOneIsNone() {
        let catalog = WatchCatalog(details: [
            "x/1": .init(title: "T", artist: "A", album: "Al", albumArtist: nil, trackNumber: 1, genre: "Hip-Hop; Jazz"),
            "x/2": .init(title: "T", artist: "A", album: "Al", albumArtist: nil, trackNumber: 2, genre: ""),
        ])

        XCTAssertEqual(catalog.genre(forPath: "x/1.m4a"), "Hip-Hop; Jazz")
        XCTAssertNil(catalog.genre(forPath: "x/2.m4a"))
        XCTAssertEqual(WatchCatalog.decoded(catalog.encoded()), catalog)
        XCTAssertFalse(String(decoding: WatchCatalog(details: ["y": .init(title: "T", artist: "A", album: "Al", albumArtist: nil, trackNumber: 1)]).encoded(), as: UTF8.self).contains("genre"))
    }

    func testStemsAreCanonicalSoADecomposedNameStillMatches() {
        let decomposed = "Bjo\u{0308}rk/Song"
        let catalog = WatchCatalog(levels: [decomposed: -10])

        XCTAssertEqual(catalog.level(forPath: "Bj\u{00F6}rk/Song.flac"), -10)
    }

    func testACatalogTransferIsToldApartFromASong() {
        XCTAssertTrue(WatchCatalogTransfer.isCatalog(WatchCatalogTransfer.metadata))
        XCTAssertFalse(WatchCatalogTransfer.isCatalog(TransferMetadata(relativePath: "a.flac", title: "", artist: "", album: "", trackNumber: 1, duration: 1).dictionary))
        XCTAssertNil(TransferMetadata(dictionary: WatchCatalogTransfer.metadata))
    }
}
