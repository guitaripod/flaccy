import XCTest
@testable import FlaccyCore

/// Mirrors the tests of `linux/library/src/folder_watch.rs`.
final class FolderPatienceTests: XCTestCase {

    private let start = ContinuousClock.now

    /// Changes the folder every half second for `seconds` and answers when it was read, and whether it was changing then.
    private func reads(of patience: inout FolderPatience, whileChangingFor seconds: Int) -> [(second: Double, isChanging: Bool)] {
        var found: [(Double, Bool)] = []
        var due: ContinuousClock.Instant?
        for step in 0 ... (seconds + 10) * 10 {
            let now = start + .milliseconds(step * 100)
            if let instant = due, now >= instant {
                due = nil
                let isChanging = patience.isStillChanging(at: now)
                found.append((Double(step) / 10, isChanging))
                if isChanging { due = patience.changed(at: now) }
            }
            if step.isMultiple(of: 5), step <= seconds * 10 { due = patience.changed(at: now) }
        }
        return found
    }

    func testAFolderIsReadOnceItHasComeToRest() {
        var patience = FolderPatience()
        let reads = reads(of: &patience, whileChangingFor: 4)
        XCTAssertEqual(reads.map(\.second), [7])
        XCTAssertEqual(reads.map(\.isChanging), [false])
    }

    func testALongCopyIsReadMeanwhileAndOnceMoreAtItsEnd() {
        var patience = FolderPatience()
        let reads = reads(of: &patience, whileChangingFor: 120)
        XCTAssertEqual(reads.map(\.second), [15, 45, 105, 123])
        XCTAssertEqual(reads.map(\.isChanging), [true, true, true, false])
        XCTAssertEqual(self.reads(of: &patience, whileChangingFor: 16).first?.second, 15, "the next copy finds it as patient as the first")
    }

    func testAReadInTheMiddleIsFollowedByAnotherThoughNothingChangesAnyMore() {
        var patience = FolderPatience()
        let reads = reads(of: &patience, whileChangingFor: 15)
        XCTAssertEqual(reads.map(\.isChanging), [true, false])
    }
}
