import FlaccyCore
import XCTest

final class KeptRowsTests: XCTestCase {

    func testASortedListKeepsWhatWasSelected() {
        XCTAssertEqual(KeptRows.selection([0, 2], from: ["a", "b", "c", "d"], to: ["d", "c", "b", "a"]), [1, 3])
    }

    func testANewSongAboveMovesTheSelectionDown() {
        XCTAssertEqual(KeptRows.selection([1], from: ["a", "b"], to: ["new", "a", "b"]), [2])
    }

    func testARemovedSongHandsItsPlaceToTheNext() {
        XCTAssertEqual(KeptRows.selection([1], from: ["a", "b", "c"], to: ["a", "c"]), [1])
        XCTAssertEqual(KeptRows.selection([1, 2], from: ["a", "b", "c", "d"], to: ["a", "d"]), [1])
    }

    func testTheLastSongRemovedHandsItsPlaceToTheOneBefore() {
        XCTAssertEqual(KeptRows.selection([2], from: ["a", "b", "c"], to: ["a", "b"]), [1])
    }

    func testAFilterThatHidesTheSelectionSelectsNothingElse() {
        XCTAssertEqual(KeptRows.selection([1], from: ["a", "b", "c", "d"], to: ["c", "d"]), [])
    }

    func testAFilterKeepsWhatIsLeftOfTheSelection() {
        XCTAssertEqual(KeptRows.selection([0, 3], from: ["a", "b", "c", "d"], to: ["b", "d"]), [1])
    }

    func testNothingSelectedStaysNothing() {
        XCTAssertEqual(KeptRows.selection([], from: ["a", "b"], to: ["a"]), [])
        XCTAssertEqual(KeptRows.selection([1], from: ["a", "b"], to: []), [])
        XCTAssertEqual(KeptRows.selection([7], from: ["a", "b"], to: ["a", "b"]), [])
    }
}
