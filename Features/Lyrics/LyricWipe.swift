import CoreGraphics
import FlaccyCore
import Foundation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

#if canImport(UIKit)
typealias LyricWipeFont = UIFont
typealias LyricWipeColor = UIColor
#else
typealias LyricWipeFont = NSFont
typealias LyricWipeColor = NSColor
#endif

/// How far the fill has got through a laid-out lyric line.
enum LyricWipeEdge: Equatable {
    case nothing
    case everything
    case at(row: Int, x: CGFloat)
}

/// One wrapped row of a line as it is painted: before the fill edge, after it,
/// or split by it.
enum LyricWipeFill: Equatable {
    case unsung
    case sung
    case edge(CGFloat)
}

/// A lyric line laid out by TextKit, so the fill edge sits where the glyphs
/// really are, with the means to paint it in two colours. It takes the place of
/// a label while its line is sung, so it breaks at the same words and sets its
/// rows where the label sets them, or the line would jump as its turn comes.
/// Mirrors the Linux client's `LyricLine` widget: the same glyphs are drawn
/// twice through clips, sung in one colour and unsung in the other, with a short
/// soft edge where they meet. Rows before the edge are sung, rows after it are not.
final class LyricWipeLayout {

    /// How far the view that paints a line reaches past the label it stands in for, on every side. A label shows the mark
    /// over a Thai vowel and the tail of an Arabic letter whole though they leave its frame; a view cuts what leaves its own.
    static let bleed: CGFloat = 12
    /// The width of the soft edge between the sung and unsung parts.
    static let edgeSoftness: CGFloat = 10
    /// The edge snaps to half a point, so a fill that moved less than that is not
    /// repainted.
    private static let edgeResolution: CGFloat = 2
    /// How many steps the soft edge is drawn in.
    private static let edgeSlices = 4

    /// The size of the label it stands in for.
    let size: CGSize
    let isRightToLeft: Bool
    /// The rows as the label sets them, each as high as the next. TextKit makes a row higher where a letter comes from
    /// another font than the line's own, as every Thai and Arabic one does.
    private(set) var rows: [CGRect] = []
    private var lines: [Line] = []
    private let baseline: CGFloat
    private let wordRanges: [NSRange]
    private let bright: Stack
    private let dim: Stack

    /// A row as TextKit laid it out.
    private struct Line {
        let glyphs: NSRange
        let fragment: CGRect
        let baseline: CGFloat
    }

    private final class Stack {
        let storage: NSTextStorage
        let manager = NSLayoutManager()
        let container: NSTextContainer

        init(text: NSAttributedString, width: CGFloat) {
            storage = NSTextStorage(attributedString: text)
            container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
            container.lineFragmentPadding = 0
            manager.addTextContainer(container)
            storage.addLayoutManager(manager)
            manager.ensureLayout(for: container)
        }

        var glyphRange: NSRange {
            manager.glyphRange(for: container)
        }
    }

    init(
        text: String, words: [LyricsWord], font: LyricWipeFont, size: CGSize,
        bright: LyricWipeColor, dim: LyricWipeColor
    ) {
        self.size = size
        baseline = Self.baseline(of: font)
        isRightToLeft = Self.startsRightToLeft(text)
        var offset = 0
        wordRanges = words.map { word in
            let length = (word.text as NSString).length
            defer { offset += length }
            return NSRange(location: offset, length: length)
        }
        let paragraph = NSParagraphStyle.endingLinesLikeALabel()
        func attributed(_ color: LyricWipeColor) -> NSAttributedString {
            NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
        }
        self.bright = Stack(text: attributed(bright), width: size.width)
        self.dim = Stack(text: attributed(dim), width: size.width)
        lines = Self.lines(of: self.bright)
        let height = size.height / CGFloat(max(lines.count, 1))
        rows = lines.indices.map { CGRect(x: 0, y: CGFloat($0) * height, width: size.width, height: height) }
    }

    private static func lines(of stack: Stack) -> [Line] {
        let glyphs = stack.glyphRange
        guard glyphs.length > 0 else { return [] }
        var lines: [Line] = []
        stack.manager.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, range, _ in
            let baseline = fragment.minY + stack.manager.location(forGlyphAt: range.location).y
            lines.append(Line(glyphs: range, fragment: fragment, baseline: baseline))
        }
        return lines
    }

    /// How far below the top of a row a label sets its letters.
    private static func baseline(of font: LyricWipeFont) -> CGFloat {
        #if canImport(UIKit)
        font.ascender
        #else
        font.ascender.rounded()
        #endif
    }

    /// Whether it still is the layout for a label of `size`.
    func fits(_ size: CGSize) -> Bool {
        abs(self.size.width - size.width) <= 0.5 && abs(self.size.height - size.height) <= 0.5
    }

    /// Where the edge sits for a clock position inside the line.
    func edge(for progress: LyricsLineProgress) -> LyricWipeEdge {
        switch progress {
        case .notStarted:
            return .nothing
        case .done:
            return .everything
        case .singing(let word, let fraction):
            guard wordRanges.indices.contains(word), !rows.isEmpty else { return .everything }
            let range = wordRanges[word]
            let glyphs = bright.manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var first: CGRect?
            bright.manager.enumerateEnclosingRects(
                forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                in: bright.container
            ) { rect, stop in
                first = rect
                stop.pointee = true
            }
            guard let first else { return .everything }
            let row = lines.firstIndex { first.midY >= $0.fragment.minY && first.midY < $0.fragment.maxY } ?? 0
            let progress = min(max(fraction, 0), 1)
            let exact = isRightToLeft
                ? first.maxX - first.width * progress
                : first.minX + first.width * progress
            return .at(row: row, x: (exact * Self.edgeResolution).rounded() / Self.edgeResolution)
        }
    }

    /// How each wrapped row is painted for an edge.
    func fills(for edge: LyricWipeEdge) -> [LyricWipeFill] {
        rows.indices.map { index in
            switch edge {
            case .nothing: return .unsung
            case .everything: return .sung
            case .at(let row, let x):
                if index == row { return .edge(x) }
                return index < row ? .sung : .unsung
            }
        }
    }

    /// Paints the line into the current graphics context, whose origin is the
    /// line's top-left corner with y growing downward.
    func draw(edge: LyricWipeEdge, in context: CGContext) {
        for (row, fill) in fills(for: edge).enumerated() {
            switch fill {
            case .sung:
                paint(bright, row: row, from: 0, to: size.width, in: context)
            case .unsung:
                paint(dim, row: row, from: 0, to: size.width, in: context)
            case .edge(let x):
                paintEdge(row: row, at: x, in: context)
            }
        }
    }

    private func paintEdge(row: Int, at x: CGFloat, in context: CGContext) {
        let half = Self.edgeSoftness / 2
        let low = min(max(x - half, 0), size.width)
        let high = min(max(x + half, 0), size.width)
        if isRightToLeft {
            paint(dim, row: row, from: 0, to: high, in: context)
            paint(bright, row: row, from: high, to: size.width, in: context)
        } else {
            paint(dim, row: row, from: low, to: size.width, in: context)
            paint(bright, row: row, from: 0, to: low, in: context)
        }
        let slice = (high - low) / CGFloat(Self.edgeSlices)
        for index in 0..<Self.edgeSlices {
            let share = (CGFloat(index) + 0.5) / CGFloat(Self.edgeSlices)
            let start = low + slice * CGFloat(index)
            paint(bright, row: row, from: start, to: start + slice, alpha: isRightToLeft ? share : 1 - share, in: context)
        }
    }

    /// Draws the letters of one row that stand between two points of its width. Nothing bounds their height, since a mark
    /// over a Thai vowel rises above the row; the letters at either end may hang over it as far as they do in a label.
    private func paint(_ stack: Stack, row: Int, from low: CGFloat, to high: CGFloat, alpha: CGFloat = 1, in context: CGContext) {
        guard high > low else { return }
        let rect = rows[row]
        let start = low <= 0 ? -rect.height : low
        let end = high >= size.width ? size.width + rect.height : high
        context.saveGState()
        context.clip(to: CGRect(x: start, y: rect.minY - rect.height, width: end - start, height: rect.height * 3))
        context.setAlpha(alpha)
        stack.manager.drawGlyphs(forGlyphRange: lines[row].glyphs, at: CGPoint(x: 0, y: rect.minY + baseline - lines[row].baseline))
        context.restoreGState()
    }

    /// Whether the line's first letter belongs to a right-to-left script.
    static func startsRightToLeft(_ text: String) -> Bool {
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            switch scalar.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF:
                return true
            default:
                return false
            }
        }
        return false
    }
}
