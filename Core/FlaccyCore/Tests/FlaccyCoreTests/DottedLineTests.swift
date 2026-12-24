import XCTest

@testable import FlaccyCore

final class DottedLineTests: XCTestCase {

    func testJoinsPlainlyInALanguageReadFromTheLeft() {
        XCTAssertEqual(
            ["FLAC", "24 bit", "1,411 kbps"].joinedByDots(fromTheRight: false),
            "FLAC\u{00A0}· 24\u{00A0}bit\u{00A0}· 1,411\u{00A0}kbps",
            "The dot stays with the fact before it, so no line begins with one"
        )
        XCTAssertEqual(["FLAC"].joinedByDots(fromTheRight: false), "FLAC")
        XCTAssertEqual(
            ["On This iPhone", "FLAC · 24/48"].joinedByDots(fromTheRight: false), "On This iPhone\u{00A0}· FLAC\u{00A0}· 24/48",
            "A fact's own dot stays where it is too"
        )
    }

    func testASentenceKeepsItsOwnDotsBesideTheWordsBeforeThem() {
        XCTAssertEqual("FLAC · 24 bit · 1,411 kbps".dotsKept, "FLAC\u{00A0}· 24\u{00A0}bit\u{00A0}· 1,411\u{00A0}kbps")
        XCTAssertEqual("1 album  ·  2 songs".dotsKept, "1\u{00A0}album\u{00A0}\u{00A0}·  2\u{00A0}songs")
        XCTAssertEqual("Nothing playing".dotsKept, "Nothing playing")
        XCTAssertEqual("Smart · 12 songs".dotsKept.dotsKept, "Smart\u{00A0}· 12\u{00A0}songs")
    }

    func testANumberStaysWithWhatItCounts() {
        XCTAssertEqual("9 hours of music".numbersKept, "9\u{00A0}hours of music")
        XCTAssertEqual("2 hr 14 min".numbersKept, "2\u{00A0}hr 14\u{00A0}min")
        XCTAssertEqual("25 \u{0443}\u{0442}\u{0432}".numbersKept, "25\u{00A0}\u{0443}\u{0442}\u{0432}")
        XCTAssertEqual("Dec 24 and 7 - 9".numbersKept, "Dec 24\u{00A0}and 7 - 9", "A number is tied to a word only")
        XCTAssertEqual("Hours: 9".numbersKept, "Hours: 9")
    }

    func testReadFromTheRightEveryFactKeepsItsPlace() {
        XCTAssertEqual(
            ["FLAC", "\u{0662}\u{0664} \u{0628}\u{062A}"].joinedByDots(fromTheRight: true),
            "\u{200F}\u{2068}FLAC\u{2069}\u{00A0}· \u{2068}\u{0662}\u{0664}\u{00A0}\u{0628}\u{062A}\u{2069}"
        )
    }
}
