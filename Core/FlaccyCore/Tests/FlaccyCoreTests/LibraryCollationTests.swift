import Foundation
import XCTest
@testable import FlaccyCore

/// Library lists sort by `LibraryCollation` keys instead of a locale-aware comparison per pair, so
/// the keys must give the order the reader's own language gives, and the index letter must match
/// the place a name sorts to.
final class LibraryCollationTests: XCTestCase {

    private func order(_ names: [String], _ identifier: String) -> [String] {
        let collation = LibraryCollation(locale: Locale(identifier: identifier))
        return collation.sorted(names) { [$0] }
    }

    func testGermanFilesUmlautsWithTheirBaseLetter() {
        XCTAssertEqual(
            order(["Zug", "Über den Wolken", "Uhr", "Ärger", "Abend", "Öl", "Ozean", "Straße nach Süden", "Strand"], "de_DE"),
            ["Abend", "Ärger", "Öl", "Ozean", "Strand", "Straße nach Süden", "Über den Wolken", "Uhr", "Zug"]
        )
    }

    func testGermanSharpSFoldsToDoubleS() {
        let collation = LibraryCollation(locale: Locale(identifier: "de_DE"))
        XCTAssertEqual(collation.key("Straße"), collation.key("Strasse"))
        XCTAssertEqual(collation.key("STRASSE"), collation.key("straße"))
    }

    func testGermanIndexLettersFoldUmlauts() {
        let collation = LibraryCollation(locale: Locale(identifier: "de_DE"))
        XCTAssertEqual(collation.indexLetter(of: "Über den Wolken"), "U")
        XCTAssertEqual(collation.indexLetter(of: "Ärzte ohne Grenzen"), "A")
        XCTAssertEqual(collation.indexLetter(of: "Ölrausch"), "O")
        XCTAssertEqual(collation.indexLetter(of: "ßtar"), "S")
        XCTAssertEqual(collation.indexLetter(of: "99 Luftballons"), "#")
        XCTAssertEqual(collation.indexLetter(of: "(What's the Story)"), "#")
        XCTAssertEqual(collation.indexLetter(of: ""), "#")
    }

    func testSwedishKeepsÅÄÖAfterZ() {
        XCTAssertEqual(
            order(["Öland", "Zorn", "Ärlig", "Åsa", "Abba", "Oskar", "Zz Top"], "sv_SE"),
            ["Abba", "Oskar", "Zorn", "Zz Top", "Åsa", "Ärlig", "Öland"]
        )
        let collation = LibraryCollation(locale: Locale(identifier: "sv_SE"))
        XCTAssertEqual(collation.indexLetter(of: "Åsa"), "Å")
        XCTAssertEqual(collation.indexLetter(of: "ärlig"), "Ä")
        XCTAssertEqual(collation.indexLetter(of: "Öland"), "Ö")
    }

    func testFinnishKeepsÄÖAfterZ() {
        XCTAssertEqual(order(["Öljy", "Äiti", "Zen", "Aamu", "Ostos"], "fi_FI"), ["Aamu", "Ostos", "Zen", "Äiti", "Öljy"])
    }

    func testDanishPutsÆØÅAfterZInItsOwnOrder() {
        XCTAssertEqual(order(["Åen", "Ølstue", "Æble", "Zebra", "Avis"], "da_DK"), ["Avis", "Zebra", "Æble", "Ølstue", "Åen"])
    }

    func testSpanishKeepsÑAfterN() {
        XCTAssertEqual(order(["Oro", "Ñandú", "Nube", "Nzbt"], "es_ES"), ["Nube", "Nzbt", "Ñandú", "Oro"])
    }

    func testEnglishFoldsAccents() {
        let collation = LibraryCollation(locale: Locale(identifier: "en_US"))
        XCTAssertEqual(collation.key("Beyoncé"), collation.key("beyonce"))
        XCTAssertEqual(collation.indexLetter(of: "Édith Piaf"), "E")
        XCTAssertEqual(order(["Zappa", "Édith Piaf", "Eagles", "Ezra"], "en_US"), ["Eagles", "Édith Piaf", "Ezra", "Zappa"])
    }

    func testOtherScriptsKeepTheirLetters() {
        let collation = LibraryCollation(locale: Locale(identifier: "de_DE"))
        XCTAssertEqual(collation.key("Йорш"), "йорш")
        XCTAssertEqual(collation.indexLetter(of: "東京事変"), "東")
    }

    func testNamesStartingWithASymbolFileWithTheDigitsBeforeTheLetters() {
        XCTAssertEqual(order(["Zappa", "東京事変", "🌊 Waves 🌊", "15 Step", "Abba"], "de_DE"), ["🌊 Waves 🌊", "15 Step", "Abba", "Zappa", "東京事変"])
        XCTAssertEqual(LibraryCollation(locale: Locale(identifier: "de_DE")).indexLetter(of: "🌊 Waves 🌊"), "#")
    }

    func testAsciiNamesSortCaseInsensitively() {
        XCTAssertEqual(order(["beta", "Alpha", "gamma", "Delta"], "de_DE"), ["Alpha", "beta", "Delta", "gamma"])
    }

    func testLaterFieldsBreakTies() {
        let collation = LibraryCollation(locale: Locale(identifier: "de_DE"))
        let albums = [("Ärzte", "Zeit"), ("Ärzte", "Ab 18"), ("Abba", "Gold")]
        XCTAssertEqual(collation.sorted(albums) { [$0.0, $0.1] }.map(\.1), ["Gold", "Ab 18", "Zeit"])
    }

    func testSwedishFilesØWithÖAndÜWithY() {
        XCTAssertEqual(order(["Öst", "Ørsta", "Öland", "Zappa"], "sv_SE"), ["Zappa", "Öland", "Ørsta", "Öst"])
        XCTAssertEqual(order(["Yngwie", "Über", "Uno"], "sv_SE"), ["Uno", "Über", "Yngwie"])
        XCTAssertEqual(LibraryCollation(locale: Locale(identifier: "sv_SE")).indexLetter(of: "Ørsta"), "Ö")
    }

    func testGermanAlbumShelfSortsLikeTheDuden() {
        let shelf = [
            "Zwischen den Welten", "Über den Wolken", "Ärger im Paradies", "Abenteuerland", "Öffentliche Ruhe",
            "Ohne dich", "Männer", "Mädchen", "Mut", "Straßenkinder", "Strassenfeger", "Sturm", "Ufo", "Übermorgen",
        ]
        XCTAssertEqual(order(shelf, "de_DE"), [
            "Abenteuerland", "Ärger im Paradies", "Mädchen", "Männer", "Mut", "Öffentliche Ruhe", "Ohne dich",
            "Strassenfeger", "Straßenkinder", "Sturm", "Über den Wolken", "Übermorgen", "Ufo", "Zwischen den Welten",
        ])
    }
}

private struct CollationNameGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
