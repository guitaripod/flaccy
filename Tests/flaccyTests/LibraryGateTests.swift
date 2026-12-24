import FlaccyEngine
import XCTest
@testable import flaccy

nonisolated final class LibraryGateTests: XCTestCase {

    /// A gate whose library opens at the try with this number, and what it started, in order.
    @MainActor
    private final class Rig {
        private(set) var tries = 0
        var started: [String] = []
        private(set) lazy var gate = LibraryGate { [unowned self] in
            tries += 1
            if tries < opensAtTry { throw CocoaError(.fileWriteOutOfSpace) }
        }
        private let opensAtTry: Int

        init(opensAtTry: Int) {
            self.opensAtTry = opensAtTry
        }
    }

    @MainActor
    func testWhatNeedsTheLibraryWaitsForItAndStartsOnceInOrder() {
        let rig = Rig(opensAtTry: 3)
        rig.gate.whenOpen { rig.started.append("services") }
        rig.gate.whenOpen { rig.started.append("window") }
        XCTAssertFalse(rig.gate.open())
        XCTAssertEqual(rig.gate.obstacle, .noSpace)
        XCTAssertFalse(rig.gate.tryAgain())
        XCTAssertEqual(rig.started, [])

        XCTAssertTrue(rig.gate.tryAgain())
        XCTAssertNil(rig.gate.obstacle)
        XCTAssertEqual(rig.started, ["services", "window"])

        XCTAssertTrue(rig.gate.open())
        rig.gate.whenOpen { rig.started.append("late") }
        XCTAssertEqual(rig.started, ["services", "window", "late"])
        XCTAssertEqual(rig.tries, 3)
    }

    @MainActor
    func testWhatStartsWithTheLibraryFindsItOpen() {
        let rig = Rig(opensAtTry: 1)
        rig.gate.whenOpen { rig.started.append(rig.gate.open() ? "open" : "closed") }
        XCTAssertTrue(rig.gate.open())
        XCTAssertEqual(rig.started, ["open"])
        XCTAssertEqual(rig.tries, 1)
    }

    @MainActor
    func testTheReasonStandsInsideItsSentence() {
        XCTAssertTrue(ClosedLibraryCopy.message(.other("SQLite 14")).contains("(SQLite 14)"))
        XCTAssertTrue(ClosedLibraryCopy.report(.other("SQLite 14")).hasSuffix("SQLite 14"))
        XCTAssertNotEqual(ClosedLibraryCopy.message(.noSpace), ClosedLibraryCopy.message(.other("SQLite 14")))
    }
}
