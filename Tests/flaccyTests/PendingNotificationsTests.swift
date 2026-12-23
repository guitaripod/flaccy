import XCTest
@testable import flaccy

/// The notification daemon can take seconds to answer, and withdrawals pile
/// up behind it: one for every activation and every change of entitlement.
nonisolated final class PendingNotificationsTests: XCTestCase {

    func testWithdrawalsWaitingForTheSystemLeaveSwiftsThreadsFree() async {
        let daemon = DispatchSemaphore(value: 0)
        let count = ProcessInfo.processInfo.activeProcessorCount * 3
        answerAll(count, of: daemon, after: 4)
        let withdrawals = (0..<count).map { _ in
            Task.detached(priority: .userInitiated) { await PendingNotifications.waitInLine { daemon.wait() } }
        }
        let otherWork = expectation(description: "other async work runs while every withdrawal waits")
        otherWork.expectedFulfillmentCount = count
        for _ in 0..<count {
            Task.detached(priority: .userInitiated) { otherWork.fulfill() }
        }

        await fulfillment(of: [otherWork], timeout: 2)

        for _ in 0..<count { daemon.signal() }
        for withdrawal in withdrawals { await withdrawal.value }
    }

    /// Lets every call go in the end, from a thread no Swift task can hold up:
    /// withdrawals that did take Swift's threads would keep the test itself
    /// from going on, and it would hang instead of failing.
    private func answerAll(_ count: Int, of daemon: DispatchSemaphore, after seconds: TimeInterval) {
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: seconds)
            for _ in 0..<count { daemon.signal() }
        }
    }

    func testACallReturnsOnlyOnceTheSystemHasAnswered() async {
        let answered = Answer()

        await PendingNotifications.waitInLine {
            Thread.sleep(forTimeInterval: 0.05)
            answered.note()
        }

        XCTAssertTrue(answered.isNoted)
    }

    /// Safe to share: every read and write of `noted` holds the lock.
    private final class Answer: @unchecked Sendable {
        private let lock = NSLock()
        private var noted = false

        var isNoted: Bool { lock.withLock { noted } }

        func note() { lock.withLock { noted = true } }
    }
}
