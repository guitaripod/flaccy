import FlaccyCore
import UIKit
import XCTest
@testable import flaccy

nonisolated final class DynamicColorThreadTests: XCTestCase {

    @MainActor func testDynamicColorsResolveOffTheMainThread() {
        let colors = AccentChoice.allCases.map(\.color) + [
            QualityBadgeView.losslessDynamicTint,
            HomeWeekCardCell.positiveColor,
            HomeWeekCardCell.negativeColor,
        ]
        let traits = [UITraitCollection(userInterfaceStyle: .light), UITraitCollection(userInterfaceStyle: .dark)]
        let resolved = expectation(description: "resolved on a background queue")
        DispatchQueue.global(qos: .userInitiated).async {
            for color in colors {
                for trait in traits {
                    _ = color.resolvedColor(with: trait)
                }
            }
            resolved.fulfill()
        }
        wait(for: [resolved], timeout: 5)
    }
}
