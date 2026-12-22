import FlaccyCore
import FlaccyEngine
import XCTest
@testable import flaccy

/// Artists are listed under their whole name, "Simon & Garfunkel" and never "Simon", and everything saved while they were
/// shown by their lead alone still leads to them: albums on Home, radios, shortcuts, widgets and wanted records.
nonisolated final class ArtistNamingTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func track(
        _ title: String, by artist: String, on album: String, number: Int = 1, albumArtist: String? = nil, codec: String = "FLAC"
    ) -> Track {
        Track(
            fileURL: LibraryPaths.root.appendingPathComponent("\(artist)/\(album)/\(number) \(title).flac", isDirectory: false),
            title: title, artist: artist, albumTitle: album, albumArtist: albumArtist,
            trackNumber: number, duration: 200, artwork: nil, dbID: Int64(number),
            codec: codec, bitDepth: 16, sampleRate: 44_100, channels: 2
        )
    }

    private func album(_ title: String, by artist: String, _ tracks: [Track]) -> Album {
        Album(title: title, artist: artist, artwork: nil, tracks: tracks, year: nil, genre: nil)
    }

    private var bookends: Album {
        album("Bookends", by: "Simon & Garfunkel", [
            track("America", by: "Simon & Garfunkel", on: "Bookends"),
            track("Overs", by: "Simon & Garfunkel feat. Percy Faith", on: "Bookends", number: 2),
        ])
    }

    private var compilation: Album {
        album("Now 40", by: AlbumCredit.variousArtists, [
            track("Wonderwall", by: "Oasis", on: "Now 40", albumArtist: AlbumCredit.variousArtists),
            track("Scarborough Fair", by: "Simon & Garfunkel", on: "Now 40", number: 2, albumArtist: AlbumCredit.variousArtists),
        ])
    }

    private var midnatt: Album {
        album("Midnatt", by: "Solveig", [track("Tide", by: "Solveig", on: "Midnatt")])
    }

    func testASongLeadsToTheAlbumThatHoldsIt() {
        let library = [midnatt, compilation, bookends]
        XCTAssertEqual(AlbumLookup.album(holding: bookends.tracks[1], in: library)?.id, bookends.id)
        XCTAssertEqual(AlbumLookup.album(holding: compilation.tracks[1], in: library)?.id, compilation.id)
        XCTAssertNil(AlbumLookup.album(holding: track("Elsewhere", by: "Nobody", on: "Nothing"), in: library))
    }

    func testANameSavedWhileArtistsWereCutLeadsToTheAlbum() {
        let library = [midnatt, compilation, bookends]
        for artist in ["Simon", "Simon & Garfunkel", "simon"] {
            XCTAssertEqual(AlbumLookup.album(titled: "Bookends", by: [artist], in: library)?.id, bookends.id, artist)
        }
        XCTAssertEqual(AlbumLookup.album(identifiedBy: "Bookends|Simon", in: library)?.id, bookends.id)
        XCTAssertEqual(
            AlbumLookup.album(filedUnder: HomeKeys.album(title: "Bookends", credit: "Simon"), in: library)?.id, bookends.id
        )
        XCTAssertNil(AlbumLookup.album(identifiedBy: "Bookends|Solveig", in: library))
        XCTAssertNil(AlbumLookup.album(titled: "Bookends", by: ["Solveig"], in: library))
    }

    /// Compilations were shown under whoever performs most of their songs.
    func testANameSavedWhileCompilationsWereFiledUnderAPerformerLeadsToTheCompilation() {
        let library = [midnatt, compilation, bookends]
        for performer in ["Oasis", "Simon"] {
            XCTAssertEqual(AlbumLookup.album(titled: "Now 40", by: [performer], in: library)?.id, compilation.id, performer)
            XCTAssertEqual(AlbumLookup.album(identifiedBy: "Now 40|\(performer)", in: library)?.id, compilation.id, performer)
            XCTAssertEqual(
                AlbumLookup.album(filedUnder: HomeKeys.album(title: "Now 40", credit: performer), in: library)?.id,
                compilation.id, performer
            )
        }
        XCTAssertNil(AlbumLookup.album(identifiedBy: "Now 40|Solveig", in: library))
    }

    func testTwoNamesOfOneAlbumAreListedOnce() {
        let plays = [
            (albumTitle: "Bookends", artist: "Simon"), (albumTitle: "Midnatt", artist: "Solveig"),
            (albumTitle: "Bookends", artist: "Simon & Garfunkel"),
        ]
        XCTAssertEqual(AlbumLookup.albums(named: plays, in: [midnatt, bookends]).map(\.id), [bookends.id, midnatt.id])
    }

    func testAnExactNameWinsOverOneThatOnlyLeadsToTheSameArtist() {
        let solo = album("Hits", by: "Simon", [track("One", by: "Simon", on: "Hits")])
        let duo = album("Hits", by: "Simon & Garfunkel", [track("Two", by: "Simon & Garfunkel", on: "Hits")])
        XCTAssertEqual(AlbumLookup.album(titled: "Hits", by: ["Simon"], in: [duo, solo])?.id, solo.id)
        XCTAssertEqual(AlbumLookup.album(titled: "Hits", by: ["Simon & Garfunkel"], in: [solo, duo])?.id, duo.id)
        XCTAssertEqual(AlbumLookup.album(identifiedBy: solo.id, in: [duo, solo])?.id, solo.id)
    }

    func testAnArtistsRecordsAreTheirsAndTheOnesTheyAppearOn() {
        let records = AlbumLookup.records(of: "Simon & Garfunkel feat. Percy Faith", in: [midnatt, compilation, bookends])
        XCTAssertEqual(records.credited.map(\.id), [bookends.id])
        XCTAssertEqual(records.appearsOn.map(\.id), [compilation.id])
    }

    func testAnArtistsTileCountsTheirRecordsAndOnlyTheirOwnSongs() {
        let library = [compilation, bookends, midnatt]

        let duo = ArtistPageLibrary(artist: "Simon & Garfunkel", among: library)
        XCTAssertEqual(duo.owned.map(\.title), ["America", "Overs", "Scarborough Fair"])
        XCTAssertEqual(ArtistPageCopy.tileLine(duo), "1 album \u{00B7} 3 songs")

        let guest = ArtistPageLibrary(artist: "Oasis", among: library)
        XCTAssertEqual(guest.owned.map(\.title), ["Wonderwall"])
        XCTAssertEqual(ArtistPageCopy.tileLine(guest), "Appears on 1 album")

        XCTAssertEqual(ArtistPageCopy.tileLine(ArtistPageLibrary(artist: "Solveig", among: library)), "1 album \u{00B7} 1 song")
    }

    func testAnArtistIsPicturedByTheirOwnRecordBeforeACompilation() {
        let covers = LibraryViewModel.firstAlbumIndex(albums: [compilation, bookends])

        XCTAssertEqual(covers[ArtistNames.key("Simon & Garfunkel")]?.id, bookends.id)
        XCTAssertEqual(covers[ArtistNames.key("Oasis")]?.id, compilation.id)
    }

    func testWhatWasStartedUnderTheShortNameIsOneThingToGoBackTo() {
        let library = [bookends, midnatt]
        let names = HomeFeedBuilder.ContextNames(
            index: HomeFeedBuilder.AlbumIndex(albums: library), roster: ArtistRoster(credits: library.flatMap(\.tracks).map(\.artist))
        )
        let old = PlaybackContext(kind: .album, id: HomeKeys.album(title: "Bookends", credit: "Simon"), title: "Bookends", subtitle: "Simon")
        let shown = HomeFeedBuilder.albumContext(bookends)
        XCTAssertEqual(names.current(old), shown)
        XCTAssertEqual(names.current(shown), shown)

        let radio = AudioPlayer.artistRadioContext("Simon & Garfunkel")
        XCTAssertEqual(names.current(AudioPlayer.artistRadioContext("Simon")), radio)
        XCTAssertEqual(names.current(radio), radio)

        let entries = [RecentContexts.Entry(context: old, playedAt: now), RecentContexts.Entry(context: shown, playedAt: now)]
        XCTAssertEqual(Set(names.current(entries).map(\.context.key)), [shown.key])

        let dismissed = names.current(dismissed: [old.key: now, shown.key: now.addingTimeInterval(-60), "mix:crate-dig": now])
        XCTAssertEqual(dismissed, [shown.key: now, "mix:crate-dig": now])
    }

    func testWhatIsNoLongerInTheLibraryKeepsTheNameItWasSavedUnder() {
        let names = HomeFeedBuilder.ContextNames(index: HomeFeedBuilder.AlbumIndex(albums: [midnatt]), roster: ArtistRoster(credits: ["Solveig"]))
        for context in [
            PlaybackContext(kind: .album, id: HomeKeys.album(title: "Gone", credit: "Simon"), title: "Gone", subtitle: "Simon"),
            AudioPlayer.artistRadioContext("Simon"),
            PlaybackContext(kind: .playlist, id: "7", title: "Mine", subtitle: ""),
            PlaybackContext(kind: .radio, id: "library", title: "Library Radio", subtitle: ""),
        ] {
            XCTAssertEqual(names.current(context), context)
        }
    }

    func testSimilarArtistsAreNamedAsTheLibraryListsThemAndEachOnce() {
        let roster = ArtistRoster(credits: ["Simon & Garfunkel", "Nick Cave & The Bad Seeds", "Nick Cave & Warren Ellis", "Bob Dylan"])
        let listed = SimilarArtistService.listed(
            [
                (name: "Bob Dylan & The Band", match: 1), (name: "Leonard Cohen", match: 0.9),
                (name: "Nick Cave & The Bad Seeds", match: 0.8), (name: "SIMON & GARFUNKEL", match: 0.7),
                (name: "Nick Cave & Warren Ellis", match: 0.4),
            ],
            besides: "Bob Dylan", in: roster
        )
        XCTAssertEqual(listed.map(\.name), ["Nick Cave", "Simon & Garfunkel"])
        XCTAssertEqual(listed.map(\.match), [0.8, 0.7])
    }

    func testAnArtistStationPlaysSongsWithGuestsAndKeepsAJointNameWhole() {
        let pool = [
            track("One", by: "Simon & Garfunkel", on: "A"),
            track("Two", by: "Simon & Garfunkel ft. Percy Faith", on: "A", number: 2),
            track("Three", by: "Mumford & Sons feat. Jerry Douglas", on: "B", number: 3),
            track("Four", by: "Other", on: "C", number: 4),
        ]
        let station = StationBuilder.artistStation(
            seedArtist: "Simon & Garfunkel", similar: [(name: "Mumford & Sons", match: 0.8)], pool: pool, excluding: [], limit: 60
        )
        XCTAssertEqual(Set(station.map(\.title)), ["One", "Two", "Three"])
    }

    func testCarPlayAndShortcutsListAnArtistOnceWithTheirAlbums() {
        let library = [bookends, compilation, midnatt]
        let songs = library.flatMap(\.tracks)
        let roster = ArtistRoster(credits: songs.map(\.artist))
        let artists = CarPlayCatalog.artists(
            albums: library, tracks: songs, roster: roster, collation: LibraryCollation(locale: Locale(identifier: "en_US"))
        )
        let duo = artists.first { $0.name == "Simon & Garfunkel" }
        XCTAssertEqual(duo?.albums.map(\.id), [bookends.id])
        XCTAssertEqual(artists.filter { $0.name.hasPrefix("Simon") }.count, 1)
        XCTAssertEqual(Set(artists.map(\.id)).count, artists.count)
        XCTAssertEqual(roster.listedName(for: HomeKeys.fold("Simon")), "Simon & Garfunkel", "a shortcut saved with the short name still finds them")
        XCTAssertEqual(ArtistEntity.tracks(by: HomeKeys.fold("Simon"), in: songs).count, 3)
    }

    func testAnActWithAJointNameIsOwnedUnderTheWholeNameAndItsLead() {
        let guest = track("Monster", by: "Kanye West feat. Jay-Z", on: "Fantasy")
        let ownership = WantlistOwnership(albums: [bookends], tracks: bookends.tracks + [guest])
        for artist in ["Simon & Garfunkel", "Simon"] {
            XCTAssertTrue(ownership.ownsAlbum(name: "Bookends", artist: artist), artist)
            XCTAssertTrue(ownership.ownsTrack(title: "America", artist: artist), artist)
            XCTAssertTrue(ownership.hasArtist(artist), artist)
        }
        XCTAssertTrue(ownership.ownsTrack(title: "Monster", artist: "Kanye West"))
        XCTAssertFalse(ownership.ownsAlbum(name: "Bookends", artist: "Garfunkel"))
        XCTAssertFalse(ownership.hasArtist("Garfunkel"))
    }

    func testASuggestionTakenOffUnderTheShortNameStaysOff() {
        func suggestions(_ artist: String) -> [WantlistRecord] {
            WantlistService.localSuggestions(albums: [album("Bookends", by: artist, [
                track("One", by: "Simon & Garfunkel", on: "Bookends", codec: "MP3"),
                track("Nine", by: "Simon & Garfunkel", on: "Bookends", number: 9, codec: "MP3"),
            ])])
        }
        XCTAssertEqual(suggestions("Simon").map(\.normKey), suggestions("Simon & Garfunkel").map(\.normKey))
        XCTAssertEqual(suggestions("Simon & Garfunkel").map(\.artist), ["Simon & Garfunkel", "Simon & Garfunkel"])
    }

    func testMergingEditionsKeepsEachSongsOwnPerformer() throws {
        let deluxe = album("Fantasy (Deluxe)", by: "Kanye West", [
            track("One", by: "Kanye West", on: "Fantasy (Deluxe)"),
            track("Two", by: "Kanye West & Pusha T", on: "Fantasy (Deluxe)", number: 2),
            track("Three", by: "Kanye West", on: "Fantasy (Deluxe)", number: 3),
        ])
        let plain = album("Fantasy", by: "Kanye West", [
            track("One", by: "KANYE WEST", on: "Fantasy"),
            track("Two", by: "Kanye West & Pusha T", on: "Fantasy", number: 2),
        ])
        let group = try XCTUnwrap(LibraryHygiene.consolidationGroups([deluxe, plain]).first)
        XCTAssertEqual(group.canonicalTitle, "Fantasy (Deluxe)")
        let retitles = group.retitles.sorted { $0.fromArtist < $1.fromArtist }
        XCTAssertEqual(retitles.map(\.fromArtist), ["KANYE WEST", "Kanye West & Pusha T"])
        XCTAssertEqual(retitles.map(\.toArtist), ["Kanye West", "Kanye West & Pusha T"])
        XCTAssertEqual(Set(retitles.map(\.toTitle)), ["Fantasy (Deluxe)"])
    }
}
