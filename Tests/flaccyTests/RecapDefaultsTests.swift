import XCTest
@testable import flaccy

final class RecapDefaultsTests: XCTestCase {

    func testRecapStartsOnSevenDays() {
        XCTAssertEqual(ChartsViewModel().selectedPeriod, .week)
    }
}
