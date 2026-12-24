import FlaccyCore
import XCTest
@testable import flaccy

nonisolated final class LyricCellTests: XCTestCase {

    @MainActor
    private func line(_ text: String, isCurrent: Bool, direction: UISemanticContentAttribute = .forceLeftToRight) -> LyricCell {
        let cell = LyricCell(style: .default, reuseIdentifier: LyricCell.reuseID)
        for view in [cell, cell.contentView, cell.lyricLabel] { view.semanticContentAttribute = direction }
        cell.configure(line: LyricsLine(start: 0, end: 5, text: text, words: [], kind: .text, background: false), isCurrent: isCurrent)
        cell.frame = CGRect(x: 0, y: 0, width: 375, height: 84)
        cell.layoutIfNeeded()
        return cell
    }

    @MainActor
    func testADimmedLineStandsAtTheMarginFromItsFirstMoment() {
        let sung = line("Every ending is a corner", isCurrent: true)
        let dimmed = line("Every ending is a corner", isCurrent: false)
        XCTAssertEqual(sung.lyricLabel.frame.minX, 28, accuracy: 0.01)
        XCTAssertEqual(dimmed.lyricLabel.frame.minX, 28, accuracy: 0.01)
        XCTAssertLessThan(dimmed.lyricLabel.frame.width, sung.lyricLabel.frame.width)
    }

    @MainActor
    func testADimmedLineReadFromTheRightStandsAtTheRightMargin() {
        let dimmed = line("كل نهاية زاوية", isCurrent: false, direction: .forceRightToLeft)
        XCTAssertEqual(dimmed.lyricLabel.frame.maxX, 375 - 28, accuracy: 0.01)
    }

    @MainActor
    func testADimmedLineStaysAtTheMarginWhenThePageGetsWider() {
        let dimmed = line("Every ending is a corner", isCurrent: false)
        dimmed.frame.size.width = 600
        dimmed.layoutIfNeeded()
        XCTAssertEqual(dimmed.lyricLabel.frame.minX, 28, accuracy: 0.01)
    }
}
