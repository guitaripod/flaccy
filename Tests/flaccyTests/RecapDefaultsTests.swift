import XCTest
@testable import flaccy

nonisolated final class RecapDefaultsTests: XCTestCase {

    @MainActor func testRecapStartsOnSevenDays() {
        XCTAssertEqual(ChartsViewModel().selectedPeriod, .week)
    }
}
