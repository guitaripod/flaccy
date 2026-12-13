import FlaccyCore
import XCTest
@testable import flaccy

/// The order and shape of the car's lists: albums and artists in the reader's alphabetical order, filed under index
/// letters, one artist per release credit however it is capitalised, and long lists cut to what a car accepts.
nonisolated final class CarPlayCatalogTests: XCTestCase {

    private let english = LibraryCollation(locale: Locale(identifier: "en_US"))

    func testAlbumsSortByTitleThenArtistIgnoringCaseAndAccents() {
        let albums = [
            album("Zebra", by: "A"), album("échos", by: "B"), album("Alpha", by: "Z"), album("alpha", by: "C"),
        ]
        let sorted = CarPlayCatalog.albums(albums, collation: english).map { "\($0.title)|\($0.artist)" }
        XCTAssertEqual(sorted, ["alpha|C", "Alpha|Z", "échos|B", "Zebra|A"])
    }

    func testArtistsMergeCapitalisationsUnderTheMostUsedSpellingWithAlbumsOldestFirst() {
        let albums = [
            album("Abbey Road", by: "The Beatles", year: "1969"),
            album("Please Please Me", by: "The Beatles", year: "1963-03-22"),
            album("Help!", by: "the beatles", year: "1965"),
            album("Undated", by: "The Beatles"),
            album("Blue", by: "Joni Mitchell", year: "1971"),
            album("Nameless", by: "   "),
        ]
        let artists = CarPlayCatalog.artists(albums, collation: english)
        XCTAssertEqual(artists.map(\.name), ["Joni Mitchell", "The Beatles"])
        XCTAssertEqual(artists[1].albums.map(\.title), ["Please Please Me", "Help!", "Abbey Road", "Undated"])
    }

    func testShelvesFileEachNameUnderItsIndexLetterInOrder() {
        let names = ["1999", "Abba", "Adele", "Bjork", "Björk", "Cher"]
        let shelves = CarPlayCatalog.shelves(names, collation: english) { $0 }
        XCTAssertEqual(shelves.map(\.letter), ["#", "A", "B", "C"])
        XCTAssertEqual(shelves.map(\.elements.count), [1, 2, 2, 1])
    }

    func testLayoutKeepsSectionsWhileEveryRowAndSectionFits() {
        let shelves = CarPlayCatalog.shelves(["Abba", "Bjork", "Cher"], collation: english) { $0 }
        guard case .sections(let fitted) = CarPlayCatalog.layout(shelves, maximumItems: 3, maximumSections: 3) else {
            return XCTFail("three rows in three sections fit a car that takes three of each")
        }
        XCTAssertEqual(fitted.map(\.letter), ["A", "B", "C"])
    }

    func testLayoutTurnsIntoLettersWhenRowsOverflowAndCutsEachLetter() {
        let names = (0..<12).map { "A\($0)" } + ["Bjork"]
        let shelves = CarPlayCatalog.shelves(names, collation: english) { $0 }
        guard case .letters(let fitted) = CarPlayCatalog.layout(shelves, maximumItems: 10, maximumSections: 50) else {
            return XCTFail("thirteen rows overflow a ten-row car")
        }
        XCTAssertEqual(fitted.map(\.letter), ["A", "B"])
        XCTAssertEqual(fitted.map(\.elements.count), [10, 1])
    }

    func testLayoutTurnsIntoLettersWhenSectionsOverflow() {
        let shelves = CarPlayCatalog.shelves(["Abba", "Bjork", "Cher"], collation: english) { $0 }
        guard case .letters(let fitted) = CarPlayCatalog.layout(shelves, maximumItems: 100, maximumSections: 2) else {
            return XCTFail("three sections overflow a two-section car")
        }
        XCTAssertEqual(fitted.count, 3)
    }

    func testEmptyLibraryLaysOutAsNoSections() {
        let shelves = CarPlayCatalog.shelves([String](), collation: english) { $0 }
        guard case .sections(let fitted) = CarPlayCatalog.layout(shelves, maximumItems: 10, maximumSections: 10) else {
            return XCTFail("nothing always fits")
        }
        XCTAssertTrue(fitted.isEmpty)
    }

    private func album(_ title: String, by artist: String, year: String? = nil) -> Album {
        let track = Track(
            fileURL: URL(fileURLWithPath: "/lib/\(artist)/\(title).flac"), title: title, artist: artist, albumTitle: title,
            albumArtist: nil, trackNumber: 1, duration: 100, artwork: nil, dbID: nil
        )
        return Album(title: title, artist: artist, artwork: nil, tracks: [track], year: year, genre: nil)
    }
}
