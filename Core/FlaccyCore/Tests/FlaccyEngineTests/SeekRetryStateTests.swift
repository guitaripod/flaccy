import FlaccyEngine
import XCTest

final class SeekRetryStateTests: XCTestCase {

    func testRetriesAreBoundedByMaxAttempts() {
        var state = SeekRetryState(maxAttempts: 3)
        XCTAssertFalse(state.isExhausted)
        XCTAssertTrue(state.nextAttempt())
        XCTAssertEqual(state.attempts, 1)
        XCTAssertTrue(state.nextAttempt())
        XCTAssertTrue(state.nextAttempt())
        XCTAssertTrue(state.isExhausted)
        XCTAssertFalse(state.nextAttempt())
        XCTAssertEqual(state.attempts, 3)
    }

    func testDefaultStateAllowsEnoughAutoAdvanceWindowAttempts() {
        var state = SeekRetryState()
        XCTAssertEqual(state.maxAttempts, 8)
        var allowed = 0
        while state.nextAttempt() { allowed += 1 }
        XCTAssertEqual(allowed, 8)
        XCTAssertTrue(state.isExhausted)
    }

    func testMinimumMaxAttemptsIsOne() {
        var state = SeekRetryState(maxAttempts: 0)
        XCTAssertEqual(state.maxAttempts, 1)
        XCTAssertTrue(state.nextAttempt())
        XCTAssertFalse(state.nextAttempt())
    }
}
