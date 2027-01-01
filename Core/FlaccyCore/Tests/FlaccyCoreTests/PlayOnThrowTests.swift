import Foundation
import XCTest
@testable import FlaccyCore

final class PlayOnThrowTests: XCTestCase {

    private let places = [
        CGRect(x: 0, y: 200, width: 100, height: 100), CGRect(x: 110, y: 200, width: 100, height: 100),
        CGRect(x: 220, y: 200, width: 100, height: 100),
    ]

    private func landing(_ x: CGFloat, _ y: CGFloat, _ dx: CGFloat, _ dy: CGFloat) -> Int? {
        PlayOn.Throw.landing(from: CGPoint(x: x, y: y), velocity: CGPoint(x: dx, y: dy), on: places)
    }

    func testACoverPutDownOnAPlaceLandsThereWhateverItsSpeed() {
        XCTAssertEqual(landing(150, 250, 0, 0), 1)
        XCTAssertEqual(landing(150, 250, -2_000, 0), 1)
    }

    func testACoverThrownAtAPlaceReachesIt() {
        XCTAssertEqual(landing(50, 50, 0, 900), 0)
        XCTAssertEqual(landing(50, 50, 550, 1_000), 1)
        XCTAssertEqual(landing(50, 50, 1_100, 1_000), 2)
    }

    func testACoverLetGoSlowlyOrThrownAwayGoesBack() {
        XCTAssertNil(landing(50, 50, 0, 200))
        XCTAssertNil(landing(50, 50, 0, -1_500))
        XCTAssertNil(landing(50, 50, -1_500, 0))
    }

    func testWithNowhereToGoItGoesBack() {
        XCTAssertNil(PlayOn.Throw.landing(from: .zero, velocity: CGPoint(x: 0, y: 2_000), on: []))
    }
}
