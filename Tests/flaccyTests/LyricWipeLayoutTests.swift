import FlaccyCore
import UIKit
import XCTest
@testable import flaccy

/// While a line is sung it is painted by `LyricWipeLayout` in place of its label. Both have to break it at the same
/// words, or the line jumps the moment its turn comes and again once it is over.
nonisolated final class LyricWipeLayoutTests: XCTestCase {

    private static let lines = [
        "We were only ever passing through the light",
        "Hold the lantern a little higher, I can almost see the shore from here",
        "Und wenn der Regen kommt, dann bleiben wir einfach stehen",
        "Kun aamu tulee, minä olen jo kaukana kaikesta tästä",
        "나는 오늘도 너를 기다리고 있어요 바람이 불어오는 이곳에서",
        "雨が降る夜にはいつもあなたの声を思い出すから",
        "夜空中最安静的那颗星一直看着我们慢慢走远",
        "كنا نمشي معا تحت ضوء القمر حتى آخر الطريق",
        "เราเดินไปด้วยกันจนสุดทางที่แสงจันทร์ส่องถึง",
    ]

    @MainActor func testALineBreaksAtTheSameWordsWhetherItIsSungOrNot() {
        let font = UIFont.systemFont(ofSize: 24, weight: .bold)
        for line in Self.lines {
            for width in stride(from: CGFloat(170), through: 400, by: 10) {
                let label = UILabel()
                label.numberOfLines = 0
                label.font = font
                label.textColor = .white
                label.text = line
                let height = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
                label.frame = CGRect(x: 0, y: 0, width: width, height: ceil(height))
                let painted = LyricWipeLayout(
                    text: line, words: [LyricsWord(start: 0, end: 1, text: line)], font: font, size: label.bounds.size, color: .white
                )

                XCTAssertEqual(painted.rows.last?.maxY ?? 0, label.bounds.height, accuracy: 0.01)
                XCTAssertEqual(painted.rows.first?.height ?? 0, font.lineHeight, accuracy: 0.5, "\(line) at \(Int(width)) points")
                let shown = Self.rows(in: label.bounds.size, count: painted.rows.count) { label.layer.render(in: $0) }
                let sung = Self.rows(in: label.bounds.size, count: painted.rows.count) { _ in painted.rows.indices.forEach(painted.draw(row:)) }

                let strayed = zip(shown.joined(), sung.joined()).map { abs($0 - $1) }.max() ?? 0
                XCTAssertLessThanOrEqual(strayed, 2, "\(line) at \(Int(width)) points: \(shown) but sung \(sung)")
            }
        }
    }

    /// The mask runs over the letters and what hangs past them, and the soft edge stays with the letter being sung.
    @MainActor func testTheSoftEdgeStandsWhereTheSingingIs() {
        let line = LyricWipeLayout(
            text: "Hold on", words: [], font: .systemFont(ofSize: 24, weight: .bold), size: CGSize(width: 176, height: 29), color: .white)
        XCTAssertEqual(line.softEdge(at: 88).lowerBound, (83 + 12) / 200, accuracy: 0.0001)
        XCTAssertEqual(line.softEdge(at: 88).upperBound, (93 + 12) / 200, accuracy: 0.0001)
        XCTAssertEqual(line.softEdge(at: 0), 0...(5 + 12) / 200)
        XCTAssertEqual(line.softEdge(at: 176).upperBound, 1)
    }

    /// Where the ink of each of `count` equally high rows begins and ends. The two are drawn by different means, so an edge
    /// may be off by a point or two; a word that moved to another row is off by its whole width.
    private static func rows(in size: CGSize, count: Int, draw: (CGContext) -> Void) -> [[Int]] {
        let width = Int(size.width), height = Int(size.height)
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ), let data = context.data else { return [] }
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        draw(context)
        UIGraphicsPopContext()
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        return (0..<count).map { row in
            let band = (row * height / count + 4)..<((row + 1) * height / count - 4)
            let inked = (0..<width).filter { x in band.contains { pixels[$0 * width + x] > 100 } }
            return [inked.first ?? 0, inked.last ?? 0]
        }
    }
}
