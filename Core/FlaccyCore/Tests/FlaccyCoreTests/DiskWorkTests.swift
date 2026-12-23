import XCTest
@testable import FlaccyCore

final class DiskWorkTests: XCTestCase {

    /// Twice as many reads as there are cores wait for a disk that does not answer.
    func testADiskThatGoesQuietHoldsNoOtherTaskUp() async {
        let answer = DispatchSemaphore(value: 0)
        let readers = 2 * ProcessInfo.processInfo.activeProcessorCount
        let reads = (0..<readers).map { index in
            Task {
                await DiskWork.run {
                    answer.wait()
                    return index
                }
            }
        }
        let late = await Deadline.value(within: .milliseconds(100)) {
            await DiskWork.run {
                answer.wait()
                return true
            }
        }
        XCTAssertNil(late)

        for _ in 0...readers { answer.signal() }
        var heard: Set<Int> = []
        for read in reads { heard.insert(await read.value) }
        XCTAssertEqual(heard, Set(0..<readers))
    }

    func testWhoeverCannotSuspendWaitsAWhileAndHearsALateAnswerOnce() {
        let nobody: @Sendable (Int?) -> Void = { _ in XCTFail("the answer was in time") }
        XCTAssertEqual(DiskWork.run(waitingAtMost: 10, { 7 }, late: nobody), 7)
        XCTAssertEqual(DiskWork.run(waitingAtMost: 10, { nil }, late: nobody), .some(nil), "nothing there is an answer too")

        let disk = DispatchSemaphore(value: 0)
        let heard = expectation(description: "the late answer")
        let began = Date()
        let answer: Int? = DiskWork.run(waitingAtMost: 0.05) {
            disk.wait()
            return 8
        } late: {
            XCTAssertEqual($0, 8)
            heard.fulfill()
        }
        XCTAssertNil(answer)
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(began), 0.05)
        disk.signal()
        wait(for: [heard], timeout: 10)
    }
}
