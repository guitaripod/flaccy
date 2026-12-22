import FlaccyCore
import XCTest
@testable import flaccy

/// Every song in the library leads to its album, however the album spells the title and artist the song carries.
nonisolated final class AlbumLookupTests: XCTestCase {

    private func track(_ title: String, by artist: String, on album: String, credit: String? = nil, file: String? = nil) -> Track {
        Track(
            fileURL: URL(fileURLWithPath: "/lib/\(file ?? "\(album)/\(title)").flac"),
            title: title, artist: artist, albumTitle: album, albumArtist: credit,
            trackNumber: 1, duration: 180, artwork: nil, dbID: nil,
            codec: "FLAC", bitDepth: 16, sampleRate: 44_100, channels: 2
        )
    }

    private func album(_ title: String, by artist: String, _ tracks: [Track]) -> Album {
        Album(title: title, artist: artist, artwork: nil, tracks: tracks, year: nil, genre: nil)
    }

    func testASongByTwoArtistsLeadsToTheAlbumFiledUnderEitherSpellingOfThem() {
        let song = track("Eternity", by: "Noriko Matsueda & Takahito Eguchi", on: "Final Fantasy X-2 Original Soundtrack")
        for artist in ["Noriko Matsueda", "Noriko Matsueda & Takahito Eguchi"] {
            let release = album("Final Fantasy X-2 Original Soundtrack", by: artist, [song])
            XCTAssertEqual(AlbumLookup.album(holding: song, in: [release]), release)
        }
    }

    func testASongOnACompilationAndOneOnASecondDiscLeadToTheirAlbums() {
        let guest = track("Guest", by: "Someone Else", on: "Score", credit: "Various Artists")
        let second = track("Thirty-Three", by: "The Band", on: "Mellon (Disc 2)")
        let score = album("Score", by: "Composer", [track("Theme", by: "Composer", on: "Score", credit: "Various Artists"), guest])
        let mellon = album("Mellon", by: "The Band", [track("Tonight", by: "The Band", on: "Mellon (Disc 1)"), second])
        XCTAssertEqual(AlbumLookup.album(holding: guest, in: [score, mellon]), score)
        XCTAssertEqual(AlbumLookup.album(holding: second, in: [score, mellon]), mellon)
    }

    func testAnAlbumIsFiledUnderItsReleaseCreditAndNotItsBusiestPerformer() {
        let score = ["Shotaro Shima", "Shotaro Shima", "Masashi Hamauzu"].enumerated().map { index, composer in
            track("Cue \(index)", by: composer, on: "Score", credit: "Various Artists")
        }
        let duet = [track("Eternity", by: "Noriko Matsueda & Takahito Eguchi", on: "Duets")]
        let shown = { (tracks: [Track]) in ArtistNames.album(credits: tracks.map(\.credit), performers: tracks.map(\.artist)) }
        XCTAssertEqual(shown(score), "Various Artists")
        XCTAssertEqual(shown(duet), "Noriko Matsueda & Takahito Eguchi")
    }

    func testTheAlbumThatHoldsTheFileWinsOverOneOfTheSameName() {
        let song = track("Intro", by: "Queen", on: "Greatest Hits", file: "b/intro")
        let other = album("Greatest Hits", by: "ABBA", [track("Intro", by: "ABBA", on: "Greatest Hits", file: "a/intro")])
        let own = album("Greatest Hits", by: "Queen", [song])
        XCTAssertEqual(AlbumLookup.album(holding: song, in: [other, own]), own)
    }

    func testAnArtistsOwnRecordComesBeforeACompilationOfTheSameNameTheyAreOn() {
        let guest = track("One", by: "Queen", on: "Hits", credit: "Various Artists", file: "various/one")
        let compilation = album("Hits", by: "Various Artists", [guest])
        let own = album("Hits", by: "Queen", [track("Two", by: "Queen feat. Guest", on: "Hits", file: "queen/two")])
        XCTAssertEqual(AlbumLookup.album(titled: "HITS", by: ["Queen feat. Guest"], in: [compilation, own]), own)
        XCTAssertEqual(AlbumLookup.album(holding: guest, in: [own, compilation]), compilation)
    }

    func testASongWhoseFileMovedIsFoundByItsNamesAndNeverOnAnotherArtistsAlbum() {
        let kept = track("Come Together", by: "The Beatles feat. Guest", on: "Abbey Road", file: "new")
        let cover = album("Abbey Road", by: "George Benson", [track("Come Together", by: "George Benson", on: "Abbey Road", file: "c")])
        let original = album("Abbey Road", by: "The Beatles", [kept])
        let moved = track("Come Together", by: "The Beatles feat. Guest", on: "Abbey Road", file: "old")
        let folded = track("Come Together", by: "The Beatles", on: "Abbey Road (2019 Remaster)", file: "gone")
        XCTAssertEqual(AlbumLookup.album(holding: moved, in: [cover, original]), original)
        XCTAssertEqual(AlbumLookup.album(holding: folded, in: [cover, original]), original)
        XCTAssertNil(AlbumLookup.album(holding: moved, in: [cover]))
    }

    func testPlaysOfTwoDiscsNameOneAlbumOnce() {
        let release = album("Mellon", by: "The Band", [track("Tonight", by: "The Band", on: "Mellon (Disc 1)", credit: "The Band")])
        let score = album("Score", by: "Composer", [track("Theme", by: "Composer", on: "Score", credit: "Various Artists")])
        let plays = [
            (albumTitle: "Mellon (Disc 2)", artist: "The Band"), (albumTitle: "Score", artist: "Various Artists"),
            (albumTitle: "Mellon (Disc 1)", artist: "The Band"), (albumTitle: "Gone", artist: "Nobody"),
        ]
        XCTAssertEqual(AlbumLookup.albums(named: plays, in: [score, release]).map(\.id), [release.id, score.id])
    }

    func testANameOfOnlyPunctuationMatchesNoOtherAlbum() {
        let song = track("Moonchild", by: "!!!", on: "???", file: "gone")
        XCTAssertNil(AlbumLookup.album(holding: song, in: [album("...", by: "!!!", [track("Other", by: "!!!", on: "...")])]))
    }
}
