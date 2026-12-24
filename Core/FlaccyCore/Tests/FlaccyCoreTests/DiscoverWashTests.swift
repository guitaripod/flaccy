import XCTest
@testable import FlaccyCore

/// How a cover's colours may stand behind words. The same cases as `linux/shared/src/discover/covers.rs`.
final class DiscoverWashTests: XCTestCase {

    private func light(_ colours: [[UInt8]]) -> Double {
        Discover.Wash.light(colours.map { (red: $0[0], green: $0[1], blue: $0[2]) })
    }

    func testAWashIsAsLightAsItsLightestFifthAndABrightSpotCountsForNothing() {
        XCTAssertEqual(light(Array(repeating: [255, 255, 255], count: 10)), 1, accuracy: 0.001)
        XCTAssertEqual(light(Array(repeating: [0, 0, 0], count: 10)), 0, accuracy: 0.001)
        XCTAssertEqual(light([]), 0)
        XCTAssertEqual(light(Array(repeating: [128, 128, 128], count: 10)), 0.502, accuracy: 0.001)
        XCTAssertEqual(light(Array(repeating: [255, 0, 0], count: 4)), 0.495, accuracy: 0.001)
        XCTAssertEqual(light(Array(repeating: [0, 255, 0], count: 4)), 0.859, accuracy: 0.001)
        func mostlyDark(_ bright: Int) -> [[UInt8]] { (0..<10).map { $0 < bright ? [255, 255, 255] : [51, 51, 51] } }
        XCTAssertEqual(light(mostlyDark(1)), 0.2, accuracy: 0.001)
        XCTAssertEqual(light(mostlyDark(2)), 1, accuracy: 0.001)
    }

    func testTheLighterTheCoverTheDeeperTheShadeAndTheFainterThePageWearsIt() {
        XCTAssertEqual(Discover.Wash.shade(0.2), 0, accuracy: 0.001)
        XCTAssertEqual(Discover.Wash.shade(0.6), 0.417, accuracy: 0.001)
        XCTAssertEqual(Discover.Wash.shade(1), 0.65, accuracy: 0.001)
        let strengths: [(light: Double, isDark: Bool, strength: Double)] = [
            (0.3, true, 0.6), (1, true, 0.28), (0, true, 0.6), (0.8, false, 0.4), (0, false, 0.2), (1, false, 0.4),
        ]
        for (light, isDark, strength) in strengths {
            XCTAssertEqual(Discover.Wash.strength(light, isDark: isDark), strength, accuracy: 0.001)
        }
    }
}
