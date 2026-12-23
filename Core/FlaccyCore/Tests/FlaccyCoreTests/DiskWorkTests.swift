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
}
