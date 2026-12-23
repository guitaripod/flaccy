import XCTest
@testable import FlaccyCore

final class DeadlineTests: XCTestCase {

    func testValueArrivesBeforeTheLimit() async {
        let value = await Deadline.value(within: .seconds(5)) { 42 }
        XCTAssertEqual(value, 42)
    }

    func testCancellableWorkPastTheLimitYieldsNil() async {
        let began = ContinuousClock.now
        let value = await Deadline.value(within: .milliseconds(100)) { () -> Int in
            try? await Task.sleep(for: .seconds(10))
            return 1
        }
        XCTAssertNil(value)
        XCTAssertLessThan(ContinuousClock.now - began, .seconds(2))
    }

    func testWorkThatIgnoresCancellationDoesNotHoldTheCaller() async {
        let began = ContinuousClock.now
        let value = await Deadline.value(within: .milliseconds(100)) { () -> Int in
            usleep(3_000_000)
            return 1
        }
        XCTAssertNil(value)
        XCTAssertLessThan(ContinuousClock.now - began, .seconds(2))
    }

    func testCancelledWorkStillReportsTheTimeout() async {
        let cancelled = expectation(description: "the read is told to stop")
        let value = await Deadline.value(within: .milliseconds(50)) { () -> Int in
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
            cancelled.fulfill()
            return 1
        }
        XCTAssertNil(value)
        await fulfillment(of: [cancelled], timeout: 2)
    }

    /// A suspended app wakes to a sleep that is over: whatever time went by, it was one step of the limit.
    func testTimeTheAppWasSuspendedTakesNoMoreThanAStep() async {
        var slept: [Duration] = []
        let hasPassed = await Deadline.letPass(.milliseconds(1_700)) { slept.append($0) }
        XCTAssertTrue(hasPassed)
        XCTAssertEqual(slept, [.milliseconds(500), .milliseconds(500), .milliseconds(500), .milliseconds(200)])
    }

    func testAWaitThatIsCalledOffDoesNotPass() async {
        let hasPassed = await Deadline.letPass(.seconds(20)) { _ in throw CancellationError() }
        XCTAssertFalse(hasPassed)
    }

    func testManyQuickReadsAllArrive() async {
        let values = await withTaskGroup(of: Int?.self) { group in
            for index in 0..<500 {
                group.addTask { await Deadline.value(within: .seconds(5)) { index } }
            }
            var collected: [Int] = []
            for await value in group { collected.append(value ?? -1) }
            return collected
        }
        XCTAssertEqual(values.sorted(), Array(0..<500))
    }
}
