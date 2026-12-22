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

    func testAnAlbumTitledInSignsHasAKeyOfItsOwn() {
        let keys = [
            ("OK Computer", "okcomputer"), ("+", "+"), ("÷", "÷"), ("=", "="), (" - ", "-"), ("( )", "()"), ("★", "★"),
            ("x", "x"), ("+4", "4"), ("", ""), ("  ", ""),
        ]
        for (title, key) in keys {
            XCTAssertEqual(LibraryHygiene.albumTitleKey(title), key, title)
        }
        let bases = [
            ("OK Computer (Deluxe Edition)", "okcomputer"), ("÷ (Deluxe)", "÷"), ("= (Tour Edition)", "="), ("- (Deluxe)", "-"),
            ("( )", "()"), ("(Remixes)", "remixes"), ("", ""),
        ]
        for (title, key) in bases {
            XCTAssertEqual(LibraryHygiene.albumBaseTitle(title, keywords: ["deluxe", "edition", "tour", "remixes"]), key, title)
        }
    }

    func testTheDiscMarkerIsReadFromEverySpelling() {
        let variants: [(String, Int)] = [
            ("Final Fantasy XIII-2 OST (Disc 1)", 1),
            ("Final Fantasy XIII-2 OST (Disc 2)", 2),
            ("Final Fantasy XIII-2 OST [Disc 3]", 3),
            ("Final Fantasy XIII-2 OST {Disc 4}", 4),
            ("Final Fantasy XIII-2 OST - Disc 1", 1),
            ("Final Fantasy XIII-2 OST – CD 2", 2),
            ("Final Fantasy XIII-2 OST — Disc 3", 3),
            ("Final Fantasy XIII-2 OST: Disc 4", 4),
            ("Final Fantasy XIII-2 OST Disc 1", 1),
            ("Final Fantasy XIII-2 OST CD2", 2),
            ("Final Fantasy XIII-2 OST CD 3", 3),
            ("Final Fantasy XIII-2 OST Disk 4", 4),
            ("Final Fantasy XIII-2 OST (Disc 1 of 4)", 1),
            ("Final Fantasy XIII-2 OST (Disc One)", 1),
            ("Final Fantasy XIII-2 OST (Disc Twelve)", 12),
            ("Final Fantasy XIII-2 OST [Side A]", 1),
            ("Final Fantasy XIII-2 OST Side B", 2),
            ("Lulu (Disc 1) [SHM-CD, UICR-1093]", 1),
            ("Lulu (Disc 2) [SHM-CD, UICR-1094]", 2),
        ]
        for (variant, expected) in variants {
            XCTAssertEqual(LibraryHygiene.discMarker(inAlbumTitle: variant)?.number, expected, variant)
        }
        XCTAssertEqual(LibraryHygiene.discMarker(inAlbumTitle: "Score [Side B]")?.label, "Side B")
    }

    func testTitlesWithoutADiscMarkerHaveNoDisc() {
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
            XCTAssertNil(LibraryHygiene.discMarker(inAlbumTitle: title), title)
        }
    }
}
