import CoreText
import UIKit
import XCTest
@testable import flaccy

/// How a shared lyric is broken into rows, which Core Text would do in the middle of a Korean word.
nonisolated final class LyricShareTextTests: XCTestCase {

    @MainActor private func rows(_ text: String, width: CGFloat) -> [String] {
        let font = LyricShareFonts.font(.modern, weight: .lyric, size: 60)
        let block = LyricShareTextBlock(text: text, font: font, width: width, alignment: .leading)
        return block.rows.map { (text as NSString).substring(with: NSRange(location: $0.range.location, length: $0.range.length)) }
    }

    @MainActor func testAKoreanWordIsNeverSplitOverTwoRows() {
        let text = "나는 오늘도 너를 기다리고 있어요 Love를 바람이 불어오는 이곳에서"
        let words = Set(text.split(separator: " ").map(String.init))
        for width in stride(from: CGFloat(320), through: 1_000, by: 20) {
            let rows = rows(text, width: width)

            XCTAssertEqual(rows.joined(), text)
            let pieces = rows.flatMap { $0.split(separator: " ").map(String.init) }
            XCTAssertTrue(Set(pieces).isSubset(of: words), "\(rows) at \(Int(width))")
        }
    }

    @MainActor func testAWordWiderThanARowIsSplitRatherThanCut() {
        let rows = rows("아주아주아주아주아주아주긴노래제목", width: 300)

        XCTAssertGreaterThan(rows.count, 1)
        XCTAssertEqual(rows.joined(), "아주아주아주아주아주아주긴노래제목")
    }

    @MainActor func testOtherLanguagesBreakWhereCoreTextSays() {
        XCTAssertEqual(rows("Only passing through the light", width: 600).joined(), "Only passing through the light")
        XCTAssertGreaterThan(rows("夜空中最安静的那颗星一直看着我们", width: 400).count, 1)
    }
}
