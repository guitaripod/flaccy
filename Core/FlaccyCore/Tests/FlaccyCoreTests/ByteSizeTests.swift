import XCTest

@testable import FlaccyCore

final class ByteSizeTests: XCTestCase {

    func testAnArabicSizeLeavesTheClosingPeriodToItsSentence() {
        XCTAssertEqual(ByteCountFormatter.withoutClosingPeriod("37.9 \u{063A}.\u{0628}.\u{200F}"), "37.9 \u{063A}.\u{0628}")
        XCTAssertEqual(ByteCountFormatter.withoutClosingPeriod("1.2 \u{062A}.\u{0628}."), "1.2 \u{062A}.\u{0628}")
    }

    func testOtherSizesStayAsTheyAre() {
        XCTAssertEqual(ByteCountFormatter.withoutClosingPeriod("37.9 GB"), "37.9 GB")
        XCTAssertEqual(ByteCountFormatter.withoutClosingPeriod("900 \u{0628}\u{0627}\u{064A}\u{062A}"), "900 \u{0628}\u{0627}\u{064A}\u{062A}")
        XCTAssertEqual(ByteCountFormatter.withoutClosingPeriod(""), "")
    }
}
