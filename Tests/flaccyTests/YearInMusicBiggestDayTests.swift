@testable import flaccy
import XCTest

nonisolated final class YearInMusicBiggestDayTests: XCTestCase {

    private func day(_ number: Int) -> Date {
        Date(timeIntervalSince1970: TimeInterval(number) * 86_400)
    }

    func testTheDayWithTheMostPlaysWins() {
        let biggest = YearInMusicService.biggestDay(in: [day(3): 4, day(1): 2, day(9): 7])
        XCTAssertEqual(biggest?.day, day(9))
        XCTAssertEqual(biggest?.plays, 7)
    }

    func testTheFirstOfEqualDaysIsNamedWhateverTheOrder() {
        for _ in 0..<20 {
            let days = (1...30).shuffled().map { (day($0), 5) }
            XCTAssertEqual(YearInMusicService.biggestDay(in: Dictionary(uniqueKeysWithValues: days))?.day, day(1))
        }
    }

    func testAYearWithoutPlaysHasNoBiggestDay() {
        XCTAssertNil(YearInMusicService.biggestDay(in: [:]))
    }
}
