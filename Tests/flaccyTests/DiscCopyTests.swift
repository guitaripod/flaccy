import FlaccyCore
import XCTest
@testable import flaccy

/// The library names discs and sides in English, and the page puts them into the reader's language.
nonisolated final class DiscCopyTests: XCTestCase {

    func testADiscKeepsItsNumber() {
        XCTAssertEqual(DiscCopy.name("Disc 2"), String(localized: "Disc \(2)"))
        XCTAssertTrue(DiscCopy.name("Disc 12").contains("12"))
    }

    func testASideKeepsItsLetter() {
        XCTAssertEqual(DiscCopy.name("Side B"), String(localized: "Side \("B")"))
        XCTAssertTrue(DiscCopy.name("Side B").hasSuffix("B"))
    }

    func testEveryNameTheLibraryGivesIsPutIntoWords() throws {
        let discs = ["Vera Holt/Low Tide/CD1/01 Undertow.flac", "Vera Holt/Low Tide/CD2/01 Afterlight.flac"]
        let sides = ["Vera Holt/Low Tide/a1 Undertow.flac", "Vera Holt/Low Tide/b1 Afterlight.flac"]
        XCTAssertEqual(try names(of: discs), [String(localized: "Disc \(1)"), String(localized: "Disc \(2)")])
        XCTAssertEqual(try names(of: sides), [String(localized: "Side \("A")"), String(localized: "Side \("B")")])
    }

    private func names(of paths: [String]) throws -> [String] {
        try XCTUnwrap(TrackOrdering.sections(paths, number: { _ in 1 }, path: { $0 })).map { DiscCopy.name($0.label) }
    }

    func testAnyOtherNameStaysAsItIs() {
        XCTAssertEqual(DiscCopy.name("Bonus"), "Bonus")
        XCTAssertEqual(DiscCopy.name("Disc of the Moon"), "Disc of the Moon")
        XCTAssertEqual(DiscCopy.name(""), "")
    }
}
