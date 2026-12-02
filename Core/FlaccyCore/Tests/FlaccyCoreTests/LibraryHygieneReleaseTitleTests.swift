import XCTest
@testable import FlaccyCore

/// The disc-marker strip that keeps the discs of one release together. Mirrored
/// case for case in `linux/library/src/keys.rs`, so the two clients fold a
/// multi-disc release the same way.
final class LibraryHygieneReleaseTitleTests: XCTestCase {

    func testEveryDiscSpellingFoldsToTheReleaseTitle() {
        let variants = [
            "Final Fantasy XIII-2 OST (Disc 1)",
            "Final Fantasy XIII-2 OST (Disc 2)",
            "Final Fantasy XIII-2 OST [Disc 3]",
            "Final Fantasy XIII-2 OST {Disc 4}",
            "Final Fantasy XIII-2 OST - Disc 1",
            "Final Fantasy XIII-2 OST – CD 2",
            "Final Fantasy XIII-2 OST — Disc 3",
            "Final Fantasy XIII-2 OST: Disc 4",
            "Final Fantasy XIII-2 OST Disc 1",
            "Final Fantasy XIII-2 OST CD2",
            "Final Fantasy XIII-2 OST CD 3",
            "Final Fantasy XIII-2 OST Disk 4",
            "Final Fantasy XIII-2 OST (Disc 1 of 4)",
            "Final Fantasy XIII-2 OST (Disc One)",
            "Final Fantasy XIII-2 OST [Side A]",
            "Final Fantasy XIII-2 OST Side B",
            "Lulu (Disc 1) [SHM-CD, UICR-1093]",
            "Lulu (Disc 2) [SHM-CD, UICR-1094]",
        ]
        for variant in variants {
            let expected = variant.hasPrefix("Lulu") ? "Lulu" : "Final Fantasy XIII-2 OST"
            XCTAssertEqual(LibraryHygiene.releaseTitle(variant), expected, variant)
        }
    }

    func testTitlesWithoutADiscMarkerComeBackUntouched() {
        let titles = [
            "Greatest Hits Vol. 1",
            "Greatest Hits Vol. 2",
            "Disc",
            "The CD",
            "Disc 0",
            "1979",
            "Score (Original Soundtrack)",
            "Score (Remastered 2011)",
            "",
        ]
        for title in titles {
            XCTAssertEqual(LibraryHygiene.releaseTitle(title), title, title)
        }
    }

    func testAReleaseTitleKeepsItsOwnCaseAndWords() {
        XCTAssertEqual(LibraryHygiene.releaseTitle("  Abbey Road (Disc 1) "), "Abbey Road")
        XCTAssertEqual(LibraryHygiene.releaseTitle("Café del Mar [CD 2]"), "Café del Mar")
    }
}
