import XCTest

@testable import FlaccyCore

final class DottedLineTests: XCTestCase {

    func testJoinsPlainlyInALanguageReadFromTheLeft() {
        XCTAssertEqual(["FLAC", "24 bit", "1,411 kbps"].joinedByDots(fromTheRight: false), "FLAC · 24 bit · 1,411 kbps")
        XCTAssertEqual(["FLAC"].joinedByDots(fromTheRight: false), "FLAC")
    }

    func testReadFromTheRightEveryFactKeepsItsPlace() {
        XCTAssertEqual(
            ["FLAC", "\u{0662}\u{0664} \u{0628}\u{062A}"].joinedByDots(fromTheRight: true),
            "\u{200F}\u{2068}FLAC\u{2069} · \u{2068}\u{0662}\u{0664} \u{0628}\u{062A}\u{2069}"
        )
    }
}
