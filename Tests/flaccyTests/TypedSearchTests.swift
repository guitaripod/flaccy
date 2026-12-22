import FlaccyCore
import FlaccyEngine
import XCTest
@testable import flaccy

/// What a person says to Siri or types into a search field finds names as the files write them, through the rules the
/// library's own search follows.
nonisolated final class TypedSearchTests: XCTestCase {

    private func artist(_ name: String) -> ArtistEntity {
        ArtistEntity(id: HomeKeys.fold(name), name: name)
    }

    private func album(_ title: String, by artist: String) -> AlbumEntity {
        AlbumEntity(album: Album(title: title, artist: artist, artwork: nil, tracks: [], year: nil, genre: nil))
    }

    func testSiriFindsAnArtistAsTheirNameIsSpoken() {
        let artists = ["AC/DC", "Garfunkel", "Guns N' Roses", "P!nk", "Simon & Garfunkel"].map(artist)
        let spoken = [
            "AC DC": "AC/DC", "Guns and Roses": "Guns N' Roses", "Pink": "P!nk", "Simon and Garfunkel": "Simon & Garfunkel",
            "garfunkel": "Garfunkel",
        ]
        for (words, name) in spoken {
            XCTAssertEqual(ArtistEntityQuery.found(words, in: artists).first?.name, name, words)
        }
        XCTAssertEqual(ArtistEntityQuery.found("garfunkel", in: artists).count, 2)
        XCTAssertTrue(ArtistEntityQuery.found("Metallica", in: artists).isEmpty)
    }

    func testSiriFindsAnAlbumByItsTitleAndItsArtist() {
        let albums = [album("Abbey Road Live", by: "Various Artists"), album("Abbey Road", by: "The Beatles"), album("Revolver", by: "The Beatles")]
        XCTAssertEqual(AlbumEntityQuery.found("abbey road", in: albums).map(\.title), ["Abbey Road", "Abbey Road Live"])
        XCTAssertEqual(AlbumEntityQuery.found("Beatles Abbey Road", in: albums).map(\.title), ["Abbey Road"])
        XCTAssertEqual(AlbumEntityQuery.found("beatles", in: albums).map(\.title), ["Abbey Road", "Revolver"])
    }

    @MainActor func testASettingIsFoundByAnyWordOfItsNameItsPageOrAnotherNameItAnswersTo() {
        let entry = SettingsSearchResultsController.Entry("Clean Library", in: .library, aliases: ["Hide Duplicate Songs"])
        for typed in ["clean", "library clean", "duplicate", "songs hide"] {
            XCTAssertTrue(entry.matches(LibrarySearch.Query(typed)), typed)
        }
        XCTAssertFalse(entry.matches(LibrarySearch.Query("equalizer")))
    }
}
