import XCTest
@testable import FlaccyCore

final class ListeningHourTests: XCTestCase {

    /// The label with plain spaces, since a time holds narrow ones that never break.
    private func label(_ hour: Int, _ locale: String) -> String {
        ListeningHour.label(hour, locale: Locale(identifier: locale)).replacingOccurrences(of: "\u{202F}", with: " ")
    }

    func testAnHourIsWrittenAsTheReadersClockShowsIt() {
        XCTAssertEqual([0, 1, 12, 13, 23].map { label($0, "en_US") }, ["12 AM", "1 AM", "12 PM", "1 PM", "11 PM"])
        XCTAssertEqual(label(13, "de_DE"), "13 Uhr")
        XCTAssertEqual(label(13, "ja_JP"), "13時")
    }

    func testABareNumberGetsItsMinutes() {
        XCTAssertEqual(label(9, "sv_SE"), "09:00")
        XCTAssertEqual(label(22, "fi_FI"), "22.00")
        XCTAssertEqual(label(22, "en_GB"), "22:00")
    }

    func testTwentyFourHoursChosenOnTheDeviceAreKept() {
        XCTAssertEqual(label(13, "en_US@hours=h23"), "13:00")
    }

    func testThePeakIsTheEarliestOfTheFullestHours() {
        var plays = [Int](repeating: 0, count: 24)
        XCTAssertNil(ListeningHour.peak(of: plays))
        XCTAssertNil(ListeningHour.peak(of: []))
        plays[7] = 3
        plays[21] = 5
        plays[23] = 5
        XCTAssertEqual(ListeningHour.peak(of: plays), 21)
    }
}
