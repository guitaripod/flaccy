import XCTest
@testable import FlaccyCore

final class StreakCalendarTests: XCTestCase {

    private let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Helsinki")!
        return calendar
    }()

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    private func grid(width: Double, cells: ClosedRange<Double>, earliest: Date? = nil, leastWeeks: Int = 53) -> StreakCalendar? {
        StreakCalendar(width: width, cells: cells, earliest: earliest, leastWeeks: leastWeeks, now: day(2026, 12, 23), calendar: calendar)
    }

    func testAPhoneShowsTheWeeksThatFitUpToTodayAndFillsItsRowWithThem() throws {
        let grid = try XCTUnwrap(grid(width: 311, cells: 15...15))
        XCTAssertEqual(grid.weeks, 17)
        XCTAssertEqual(grid.cell, 15)
        XCTAssertEqual(grid.height, 7 * 15 + 6 * 3)
        XCTAssertEqual(Double(grid.weeks - 1) * grid.weekStep + grid.cell, 311, accuracy: 0.001)
        XCTAssertEqual(grid.day(week: 16, weekday: 3), calendar.startOfDay(for: day(2026, 12, 23)))
        XCTAssertNil(grid.day(week: 16, weekday: 4))
    }

    func testTheNewestWeeksStayInViewHoweverLongTheHistoryIs() throws {
        for year in [2006, 2016, 2025] {
            for (width, cells) in [(311.0, 15.0...15.0), (388, 5.5...14), (892, 5.5...14)] {
                let grid = try XCTUnwrap(grid(width: width, cells: cells, earliest: day(year, 3, 4)))
                XCTAssertLessThanOrEqual(Double(grid.weeks - 1) * grid.weekStep + grid.cell, width + 0.001, "\(year) in \(width)")
                XCTAssertEqual(grid.day(week: grid.weeks - 1, weekday: 3), grid.today, "\(year) in \(width)")
                XCTAssertTrue(cells.contains(grid.cell), "\(year) in \(width)")
            }
        }
    }

    func testAYearFitsANarrowPageWithSmallerDaysAndAWideOneWithLargerOnes() throws {
        let narrow = try XCTUnwrap(grid(width: 388, cells: 5.5...14))
        XCTAssertEqual(narrow.weeks, 53)
        XCTAssertLessThan(narrow.cell, 6)
        XCTAssertLessThan(narrow.height, 55)
        let wide = try XCTUnwrap(grid(width: 892, cells: 5.5...14))
        XCTAssertEqual(wide.weeks, 53)
        XCTAssertGreaterThan(wide.cell, 13)
        let widest = try XCTUnwrap(grid(width: 2_000, cells: 5.5...14))
        XCTAssertEqual(widest.cell, 14)
        XCTAssertEqual(widest.weekStep, 17)
    }

    func testWeeksNobodyLookedUpAreNotShownAsSilentOnes() throws {
        XCTAssertEqual(try XCTUnwrap(grid(width: 2_000, cells: 5.5...14)).weeks, 53)
        XCTAssertEqual(try XCTUnwrap(grid(width: 2_000, cells: 5.5...14, earliest: day(2025, 1, 1))).weeks, 104)
        XCTAssertEqual(try XCTUnwrap(grid(width: 2_000, cells: 5.5...14, earliest: day(2026, 12, 20), leastWeeks: 1)).weeks, 1)
    }

    func testEveryDayFollowsTheOneBeforeAlsoWhereTheClocksChange() throws {
        let grid = try XCTUnwrap(grid(width: 892, cells: 5.5...14))
        var last: Date?
        for week in 0..<grid.weeks {
            for weekday in 0..<StreakCalendar.daysInWeek {
                guard let day = grid.day(week: week, weekday: weekday) else { continue }
                XCTAssertEqual(calendar.startOfDay(for: day), day)
                XCTAssertEqual(calendar.component(.weekday, from: day), weekday + 1)
                if let last { XCTAssertEqual(calendar.dateComponents([.day], from: last, to: day).day, 1) }
                last = day
            }
        }
        XCTAssertEqual(last, grid.today)
    }

    func testAMonthIsNamedAboveTheFirstWeekThatBeginsInItAndTheRestOfAnOlderOneIsNot() throws {
        let grid = try XCTUnwrap(grid(width: 388, cells: 5.5...14))
        let names = grid.months { _ in 24 }.map { calendar.component(.month, from: $0.day) }
        XCTAssertEqual(names, Array(1...12))
        let roomy = grid.months { _ in 3 }.map { calendar.component(.month, from: $0.day) }
        XCTAssertEqual(roomy, [12] + Array(1...12))
    }

    func testNoNameRunsIntoTheNextOrOffTheEndOfTheRow() {
        let places = StreakCalendar.labelPlaces
        XCTAssertEqual(places([0, 20, 54], [18, 18, 18], 100), [nil, 20, 54])
        XCTAssertEqual(places([0, 22, 54], [18, 18, 18], 100), [0, 22, 54])
        XCTAssertEqual(places([0, 34, 68, 95], [18, 18, 18, 18], 100), [0, 34, nil, 82])
        XCTAssertEqual(places([0, 34, 68, 102], [32, 32, 32, 32], 200), [nil, 34, nil, 102])
        XCTAssertEqual(places([0], [30], 20), [nil])
        XCTAssertEqual(places([], [], 20), [])
    }

    func testThereIsNoCalendarWithoutRoomForADay() {
        XCTAssertNil(grid(width: 0, cells: 5.5...14))
        XCTAssertNil(grid(width: 5, cells: 5.5...14))
        XCTAssertEqual(grid(width: 15, cells: 15...15)?.weeks, 1)
    }
}
