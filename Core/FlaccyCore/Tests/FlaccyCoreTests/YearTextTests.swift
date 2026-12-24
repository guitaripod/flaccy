import XCTest

@testable import FlaccyCore

final class YearTextTests: XCTestCase {

    func testAYearIsNeverGrouped() {
        XCTAssertEqual(2026.asYear(in: Locale(identifier: "en_US")), "2026")
        XCTAssertEqual(2026.asYear(in: Locale(identifier: "de_DE")), "2026")
    }

    func testAYearWearsTheDigitsOfItsLanguage() {
        XCTAssertEqual(1448.asYear(in: Locale(identifier: "ar_SA")), "\u{0661}\u{0664}\u{0664}\u{0668}")
        XCTAssertEqual(2026.asYear(in: Locale(identifier: "ar_AE")), "2026")
    }
}
