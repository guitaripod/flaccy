import FlaccyCore
import UIKit
import XCTest
@testable import flaccy

/// Titles that were cut or broken in two in a language with longer words, at the width of the smallest iPhone.
nonisolated final class WholeTitlesTests: XCTestCase {

    @MainActor func testAPresetCardIsAsWideAsItsLongestWord() throws {
        XCTAssertEqual(try presetCard(named: "Flat").width, EqualizerPresetCard.size.width)
        XCTAssertEqual(try presetCard(named: "Bass Boost").width, EqualizerPresetCard.size.width)
        for name in ["Bassverstärkung", "Тонкомпенсация", "Renforcement des basses", "Diskantsaukning"] {
            let card = try presetCard(named: name)
            XCTAssertGreaterThan(card.width, EqualizerPresetCard.size.width, name)
            XCTAssertLessThanOrEqual(widestWord(of: card.label), card.label.bounds.width, name)
        }
    }

    @MainActor func testAHeadingOfChartsTooLongForItsLineTakesASecondOne() throws {
        let short = try chartsHeading("Top Artists"), long = try chartsHeading("Vinsælustu listamennirnir")
        XCTAssertGreaterThan(long.height, short.height)
        for heading in [short, long] {
            let text = try XCTUnwrap(heading.label.attributedText)
            let needed = text.boundingRect(
                with: CGSize(width: heading.label.bounds.width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin, context: nil
            )
            XCTAssertLessThanOrEqual(needed.height, heading.label.bounds.height + 1, text.string)
            XCTAssertLessThanOrEqual(widestWord(of: heading.label), heading.label.bounds.width, text.string)
        }
    }

    @MainActor private func presetCard(named name: String) throws -> (label: UILabel, width: CGFloat) {
        let card = EqualizerPresetCard()
        card.configure(name: name, points: [0, 0], isCurrent: false, tint: .systemPink)
        card.frame.size = card.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        card.layoutIfNeeded()
        return (try label(in: card), card.bounds.width)
    }

    @MainActor private func chartsHeading(_ title: String) throws -> (label: UILabel, height: CGFloat) {
        let header = RecapHeaderView(frame: CGRect(x: 0, y: 0, width: 343, height: 48))
        header.configure(title: title, onPlay: {}, onShuffle: {}, onShare: {})
        header.frame.size = header.systemLayoutSizeFitting(
            CGSize(width: 343, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        )
        header.layoutIfNeeded()
        return (header.label, header.bounds.height)
    }

    @MainActor private func label(in view: UIView) throws -> UILabel {
        try XCTUnwrap(view.subviews.lazy.compactMap { $0 as? UILabel }.first)
    }

    @MainActor private func widestWord(of label: UILabel) -> CGFloat {
        label.attributedText.map(WholeWords.widestPiece(of:)) ?? 0
    }
}
