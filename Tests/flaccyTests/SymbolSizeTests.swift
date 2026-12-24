import UIKit
import XCTest
@testable import flaccy

nonisolated final class SymbolSizeTests: XCTestCase {

    @MainActor private func height(_ configuration: UIImage.SymbolConfiguration) -> CGFloat {
        UIImage(systemName: "circle.fill", withConfiguration: configuration)?.size.height ?? 0
    }

    /// The words beside such a symbol stop at `maxSize`; one made from their font went on growing with the text size and
    /// ran out of its chip.
    @MainActor func testASymbolStopsGrowingWhereTheWordsBesideItDo() {
        let largest = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
        let capped = height(.scaled(.subheadline, size: 11, weight: .semibold, maxSize: 17, compatibleWith: largest))
        XCTAssertEqual(capped, height(UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)))
        let free = height(.scaled(.subheadline, size: 11, weight: .semibold, maxSize: 100, compatibleWith: largest))
        XCTAssertGreaterThan(free, capped)
    }

    /// A small arrow beside a link keeps its share of the words' size, with or without a limit to them.
    @MainActor func testASymbolSmallerThanTheWordsKeepsItsShare() {
        var free = UIButton.Configuration.plain()
        free.setWords(.footnote, size: 13, weight: .semibold, symbol: 10)
        XCTAssertEqual(
            free.preferredSymbolConfigurationForImage,
            .scaled(.footnote, size: 10, weight: .semibold, maxSize: 1000)
        )
        var capped = UIButton.Configuration.plain()
        capped.setWords(.footnote, size: 20, weight: .semibold, maxSize: 20, symbol: 10)
        XCTAssertEqual(
            capped.preferredSymbolConfigurationForImage,
            UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        )
    }

    /// A page stays open while the reader changes the text size.
    @MainActor func testTheSymbolBesideAButtonsWordsFollowsTheTextSize() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        var configuration = UIButton.Configuration.plain()
        configuration.title = "Words"
        configuration.image = UIImage(systemName: "circle.fill")
        let button = UIButton(configuration: configuration)
        button.keepSymbolInStep(.subheadline, size: 11, weight: .semibold, maxSize: 17)
        let glyph = UIImageView(image: UIImage(systemName: "circle.fill"))
        glyph.keepSymbolInStep(.subheadline, size: 11, weight: .semibold, maxSize: 17)
        [button, glyph].forEach(window.addSubview)
        for (size, points) in [(UIContentSizeCategory.accessibilityExtraExtraExtraLarge, 17), (.large, 11)] as [(UIContentSizeCategory, CGFloat)] {
            window.traitOverrides.preferredContentSizeCategory = size
            window.updateTraitsIfNeeded()
            [button, glyph].forEach { $0.updateTraitsIfNeeded() }
            let expected = UIImage.SymbolConfiguration(pointSize: points, weight: .semibold)
            XCTAssertEqual(button.configuration?.preferredSymbolConfigurationForImage, expected, size.rawValue)
            XCTAssertEqual(glyph.preferredSymbolConfiguration, expected, size.rawValue)
        }
    }
}
