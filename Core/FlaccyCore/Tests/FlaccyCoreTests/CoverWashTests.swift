import XCTest
@testable import FlaccyCore

final class CoverWashTests: XCTestCase {

    private func assertEqual(
        _ color: SIMD3<Double>, _ expected: SIMD3<Double>, file: StaticString = #filePath, line: UInt = #line
    ) {
        for channel in 0..<3 {
            XCTAssertEqual(color[channel], expected[channel], accuracy: 0.001, file: file, line: line)
        }
    }

    func testADarkCoverTintsThePageInItsOwnHue() {
        let wash = CoverWash(average: [0.10, 0.08, 0.14])
        XCTAssertEqual(wash.gain, 5, accuracy: 0.001)
        assertEqual(wash.color([0.10, 0.08, 0.14]), [0.9147, 0.8827, 0.9787])
    }

    func testABrightCoverIsOnlyThinnedOut() {
        let wash = CoverWash(average: [0.9, 0.7, 0.2])
        XCTAssertEqual(wash.gain, 1)
        assertEqual(wash.color([1, 1, 1]), [1, 1, 1])
        assertEqual(wash.color([0.9, 0.7, 0.2]), [1, 0.968, 0.84])
    }

    func testAGreyCoverStaysGrey() {
        assertEqual(CoverWash.pastel(of: [0.3, 0.3, 0.3]), [0.952, 0.952, 0.952])
    }

    func testABlackCoverStaysCalm() {
        let wash = CoverWash(average: .zero)
        XCTAssertEqual(wash.gain, 6)
        assertEqual(wash.color(.zero), .init(repeating: CoverWash.lift))
    }

    func testAThickerWashKeepsMoreOfTheColour() {
        let thin = CoverWash.pastel(of: [0.1, 0.05, 0.2])
        let thick = CoverWash.pastel(of: [0.1, 0.05, 0.2], lift: 0.7)
        XCTAssertLessThan(thick.y, thin.y)
        XCTAssertGreaterThan(thick.z - thick.y, thin.z - thin.y)
    }

    func testNoCoverMakesThePageTooDarkForItsWords() {
        for red in 0...5 {
            for green in 0...5 {
                for blue in 0...5 {
                    let color = SIMD3(Double(red), Double(green), Double(blue)) / 5
                    let pastel = CoverWash.pastel(of: color)
                    XCTAssertGreaterThanOrEqual(pastel.min(), CoverWash.lift - 0.001)
                    XCTAssertLessThanOrEqual(pastel.max(), 1.001)
                }
            }
        }
    }
}
