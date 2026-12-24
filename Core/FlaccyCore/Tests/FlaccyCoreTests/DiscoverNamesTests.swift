@testable import FlaccyCore
import XCTest

/// How the library's names meet the catalogue's: other names of artists and albums, editions, ways to write one title and
/// the halves of a double album. `linux/shared/src/discover/world.rs`, `person.rs` and `find.rs` hold the same cases.
final class DiscoverNamesTests: XCTestCase {

    private func album(_ id: String, _ title: String, also: [String] = [], date: String = "", popularity: Int = 50, songs: Int = 10) -> Discover.Album {
        Discover.Album(id: id, title: title, also: also, credit: "Rook", artists: [0], date: date, popularity: popularity, songs: songs)
    }

    private func world(_ albums: [Discover.Album], also: [String] = []) -> Discover.World {
        Discover.World(Discover.Catalog(date: "2026-12-20", artists: [Discover.Artist(id: "rook", name: "Rook", also: also)], albums: albums))
    }

    private func found(_ world: Discover.World, _ title: String, by artist: String = "Rook", year: Int = 0) -> String? {
        DiscoverLibrary.find(world, title: title, credit: artist, year: year).map { world.album($0).id }
    }

    private func place(_ world: Discover.World, _ album: String, having library: [(title: String, songs: Int)]) -> Discover.Place? {
        let shelved = library.map { DiscoverLibrary.Shelved(title: $0.title, artist: "Rook", year: nil, songs: $0.songs) }
        let person = Discover.Person(world, DiscoverLibrary.known(albums: shelved, plays: [], wanted: [], dismissed: []))
        return world.place(album).map { person.place(world, $0) }
    }

    func testAnotherNameFindsTheSameArtistAndAlbum() {
        let world = world([album("first", "First Rook", also: ["最初", "The Black Album"]), album("second", "Second Rook")], also: ["ルーク", "The Castle"])
        for (artist, title) in [("ルーク", "最初"), ("Rook", "First Rook"), ("Castle", "Black Album"), ("Rook", "First Rook (The Black Album)"), ("The Castle", "First Rook 20th Anniversary Edition")] {
            XCTAssertEqual(found(world, title, by: artist), "first", title)
        }
        XCTAssertEqual(DiscoverLibrary.artist(world, named: "the castle", id: nil), 0)
        XCTAssertNil(found(world, "First Rook", by: "Heron"))
    }

    func testOfTwoWithOneBaseTheOneSpelledAlikeIsMeant() {
        let world = world([album("article", "The Rook", date: "1967", popularity: 60), album("bare", "Rook", date: "1971", popularity: 80)])
        XCTAssertEqual(found(world, "The Rook", year: 1971), "article")
        XCTAssertEqual(found(world, "Rook"), "bare")
        XCTAssertEqual(found(world, "The Rook (Deluxe)"), "article")
    }

    func testOfTwoWithOneNameTheYearDecidesAndThenTheBetterKnown() {
        let world = world([album("blue", "Rook", date: "1994-05-10", popularity: 60), album("green", "Rook", date: "2001-05-15", popularity: 40)])
        XCTAssertEqual([0, 2001, 1994].map { found(world, "Rook", year: $0) }, ["blue", "green", "blue"])
    }

    func testAnAlbumOfThatTitleComesBeforeOneThatIsAlsoCalledSo() {
        let world = world([album("first", "First Rook", also: ["Second Rook"], popularity: 90), album("second", "Second Rook", popularity: 20)])
        XCTAssertEqual(found(world, "Second Rook"), "second")
    }

    func testHalfADoubleTitleNamesTheAlbumWhenNothingElseDoes() {
        let world = world([album("double", "Feathers/The Long Flight"), album("smooth", "39/Moult"), album("flight", "The Long Flight")])
        XCTAssertEqual(["Feathers", "Moult", "39", "The Long Flight"].map { found(world, $0) }, ["double", "smooth", nil, "flight"])
    }

    func testEditionsAreOneAlbumAndHalvesAddUp() {
        let world = world([album("first", "First Rook"), album("double", "Feathers/The Long Flight", songs: 20)])
        XCTAssertEqual(place(world, "first", having: [("First Rook", 4), ("The First Rook", 5)]), .part(5))
        XCTAssertEqual(place(world, "double", having: [("Feathers", 9)]), .part(9))
        XCTAssertEqual(place(world, "double", having: [("Feathers", 9), ("The Long Flight", 11)]), .owned)
    }

    func testSearchAnswersToAnotherNameAsWellAsToTheTitle() {
        let world = world([album("first", "First Rook", popularity: 90), album("third", "Third Rook", also: ["Rookery", "The Grey Album"], popularity: 5)], also: ["The Evergreens"])
        let finder = Discover.Finder(world)
        for text in ["grey album", "rook grey", "rookery"] {
            XCTAssertEqual(finder.found(world, text, artists: 5, albums: 5).albums.map { world.album($0).id }, ["third"], text)
        }
        XCTAssertEqual(finder.found(world, "evergreens", artists: 5, albums: 0).artists, [0])
    }

    func testATitleKeepsTheLibrarysKeyBesideItsBase() {
        XCTAssertEqual(Discover.Names.title("The Greatest Hits, Vol. One (Deluxe Edition)"), Discover.Title(base: "greatesthitsvol1", exact: "thegreatesthitsvolone"))
    }
}
