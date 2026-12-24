import UIKit
import XCTest
@testable import flaccy

/// Small views stand side by side, centred on their line, and go on below where it is full, from the side the language
/// reads from.
nonisolated final class WrappingRowTests: XCTestCase {

    private final class Block: UIView {
        private let size: CGSize

        init(_ width: CGFloat, _ height: CGFloat = 20) {
            size = CGSize(width: width, height: height)
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func sizeThatFits(_ size: CGSize) -> CGSize { self.size }
    }

    @MainActor func testAFullLineGoesOnBelow() {
        let blocks = [Block(100), Block(90, 26), Block(120), Block(60)]
        let row = laidOut(blocks, width: 200)
        XCTAssertEqual(blocks.map(\.frame), [
            CGRect(x: 0, y: 3, width: 100, height: 20),
            CGRect(x: 108, y: 0, width: 90, height: 26),
            CGRect(x: 0, y: 34, width: 120, height: 20),
            CGRect(x: 128, y: 34, width: 60, height: 20),
        ])
        XCTAssertEqual(row.intrinsicContentSize.height, 54)

        row.frame.size.width = 400
        row.layoutIfNeeded()
        XCTAssertEqual(Set(blocks.map(\.frame.midY)), [13])
        XCTAssertEqual(row.intrinsicContentSize.height, 26)
    }

    @MainActor func testAViewWiderThanTheRowIsHeldInIt() {
        let blocks = [Block(40), Block(300), Block(40)]
        let row = laidOut(blocks, width: 200)
        XCTAssertEqual(blocks[1].frame, CGRect(x: 0, y: 28, width: 200, height: 20))
        XCTAssertEqual(row.intrinsicContentSize.height, 76)
    }

    @MainActor func testItBeginsAtTheRightWhereTheLanguageDoes() {
        let blocks = [Block(100), Block(90), Block(120)]
        let row = WrappingRow(spacing: 8)
        row.semanticContentAttribute = .forceRightToLeft
        row.show(blocks)
        row.frame = CGRect(x: 0, y: 0, width: 200, height: 0)
        row.layoutIfNeeded()
        XCTAssertEqual(blocks.map(\.frame.maxX), [200, 92, 200])
        XCTAssertEqual(blocks.map(\.frame.minY), [0, 0, 28])
    }

    @MainActor func testTheLinesMayStandCloserThanTheViewsOnThem() {
        let blocks = [Block(100), Block(90), Block(120)]
        let row = WrappingRow(spacing: 8, lineSpacing: 4)
        row.show(blocks)
        row.frame = CGRect(x: 0, y: 0, width: 200, height: 0)
        row.layoutIfNeeded()
        XCTAssertEqual(blocks.map(\.frame.origin), [CGPoint(x: 0, y: 0), CGPoint(x: 108, y: 0), CGPoint(x: 0, y: 24)])
        XCTAssertEqual(row.intrinsicContentSize.height, 44)
    }

    @MainActor func testAnEmptyRowTakesNoRoom() {
        let row = laidOut([Block(40)], width: 200)
        row.show([])
        row.layoutIfNeeded()
        XCTAssertEqual(row.intrinsicContentSize.height, 0)
    }

    @MainActor private func laidOut(_ views: [UIView], width: CGFloat) -> WrappingRow {
        let row = WrappingRow(spacing: 8)
        row.show(views)
        row.frame = CGRect(x: 0, y: 0, width: width, height: 0)
        row.layoutIfNeeded()
        return row
    }
}
