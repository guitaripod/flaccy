import XCTest
@testable import FlaccyCore

/// The day a Discover page is made for: the person's own date, turning over at five in the morning.
final class DiscoverDayTests: XCTestCase {

    func testACountOfDaysIsWrittenAsItsDate() {
        XCTAssertEqual(Discover.Dates.written(0), "1970-01-01")
        XCTAssertEqual(Discover.Dates.written(-951), "1967-05-26")
        for day in stride(from: -40_000, to: 60_000, by: 7) { XCTAssertEqual(Discover.Dates.days(Discover.Dates.written(day)), day) }
    }

    func testAnEveningThatRunsPastMidnightKeepsItsDay() {
        let midnight = Date(timeIntervalSince1970: 1_798_063_200)
        func day(_ hours: Double) -> Discover.Day { Discover.Day(at: midnight.addingTimeInterval(hours * 3_600), secondsFromGMT: 2 * 3_600) }
        XCTAssertEqual(day(0), Discover.Day(date: "2026-12-23", number: 20_810))
        XCTAssertEqual(day(4.9).date, "2026-12-23")
        XCTAssertEqual(day(5), Discover.Day(date: "2026-12-24", number: 20_811))
        XCTAssertEqual(day(-19.1).date, "2026-12-22")
    }
}
