import UIKit
import XCTest
@testable import flaccy

/// A page keeps its layout while its bars fold away under a scrolling finger.
nonisolated final class RestingRoomTests: XCTestCase {

    private let page = CGSize(width: 440, height: 956)

    func testBarsThatFoldAwayLeaveTheRoomAsItWas() {
        var resting = RestingRoom()
        let whole = resting.room(in: page, under: UIEdgeInsets(top: 168, left: 0, bottom: 145, right: 0))
        XCTAssertEqual(whole, CGSize(width: 440, height: 643))
        XCTAssertEqual(resting.room(in: page, under: UIEdgeInsets(top: 116, left: 0, bottom: 80, right: 0)), whole)
        XCTAssertEqual(resting.room(in: page, under: UIEdgeInsets(top: 168, left: 0, bottom: 145, right: 0)), whole)
    }

    func testABarThatArrivesTakesItsRoom() {
        var resting = RestingRoom()
        _ = resting.room(in: page, under: UIEdgeInsets(top: 116, left: 0, bottom: 83, right: 0))
        let withPlayer = resting.room(in: page, under: UIEdgeInsets(top: 116, left: 0, bottom: 145, right: 0))
        XCTAssertEqual(withPlayer, CGSize(width: 440, height: 695))
    }

    func testAPageThatIsTurnedOrResizedIsMeasuredAfresh() {
        var resting = RestingRoom()
        _ = resting.room(in: page, under: UIEdgeInsets(top: 168, left: 0, bottom: 145, right: 0))
        let turned = resting.room(
            in: CGSize(width: 956, height: 440), under: UIEdgeInsets(top: 54, left: 62, bottom: 83, right: 62)
        )
        XCTAssertEqual(turned, CGSize(width: 832, height: 303))
    }
}
