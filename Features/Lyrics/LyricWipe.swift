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
/// Rows before the fill edge are sung, rows after it are not, and the row it is in goes from one to the other over a short
/// soft edge.
final class LyricWipeLayout {

    /// How far the view that paints a line reaches past the label it stands in for, on every side. A label shows the mark
    /// over a Thai vowel and the tail of an Arabic letter whole though they leave its frame; a view cuts what leaves its own.
    static let bleed: CGFloat = 12
    /// The width of the soft edge between the sung and unsung parts.
    static let edgeSoftness: CGFloat = 10
    /// The edge snaps to half a point, so a fill that moved less than that is not
    /// repainted.
    private static let edgeResolution: CGFloat = 2

    /// The size of the label it stands in for.
    let size: CGSize
    let isRightToLeft: Bool
    /// The rows as the label sets them, each as high as the next. TextKit makes a row higher where a letter comes from
    /// another font than the line's own, as every Thai and Arabic one does.
    private(set) var rows: [CGRect] = []
    private var lines: [Line] = []
    private let baseline: CGFloat
    private let wordRanges: [NSRange]
    private let ink: Stack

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
        text: String, words: [LyricsWord], font: LyricWipeFont, size: CGSize, color: LyricWipeColor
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
        ink = Stack(
            text: NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: color, .paragraphStyle: NSParagraphStyle.endingLinesLikeALabel(),
            ]),
            width: size.width)
        lines = Self.lines(of: ink)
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
            let glyphs = ink.manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var first: CGRect?
            ink.manager.enumerateEnclosingRects(
                forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                in: ink.container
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

    /// Paints the letters of one row into the current graphics context, whose origin is the line's top-left corner with y
    /// growing downward.
    func draw(row: Int) {
        guard rows.indices.contains(row) else { return }
        ink.manager.drawGlyphs(forGlyphRange: lines[row].glyphs, at: CGPoint(x: 0, y: rows[row].minY + baseline - lines[row].baseline))
    }

    /// Where the soft edge begins and ends across a row painted `bleed` past the line on either side, as shares of that
    /// width. An edge at an end of the line takes in what hangs over it.
    func softEdge(at x: CGFloat) -> ClosedRange<CGFloat> {
        let width = size.width + 2 * Self.bleed
        let low = x - Self.edgeSoftness / 2, high = x + Self.edgeSoftness / 2
        let from = low <= 0 ? 0 : min(low, size.width) + Self.bleed
        let to = high >= size.width ? width : max(high, 0) + Self.bleed
        return from / width...max(to, from) / width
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

/// Shows a laid-out line with its fill. The letters of each row are painted once, and as they are sung only the mask over
/// one row moves, so a frame of singing paints nothing and never waits for a picture the display still shows.
@MainActor
final class LyricWipePicture {

    /// How bright what is still to be sung stands beside what has been.
    static let unsung: CGFloat = 0.4

    let layer = CALayer()
    private let layout: LyricWipeLayout
    private let rows: [CALayer]
    private let edge = CAGradientLayer()
    private let unsung: CGFloat

    /// `layer` spans the line itself and lets its rows reach past it.
    init(_ layout: LyricWipeLayout, scale: CGFloat, unsung: CGFloat = LyricWipePicture.unsung) {
        self.layout = layout
        self.unsung = unsung
        rows = layout.rows.enumerated().map { index, rect in
            let row = CALayer()
            row.frame = rect.insetBy(dx: -LyricWipeLayout.bleed, dy: -LyricWipeLayout.bleed)
            row.contentsScale = scale
            row.contents = Self.picture(of: index, in: layout, frame: row.frame, scale: scale)
            return row
        }
        layer.frame = CGRect(origin: .zero, size: layout.size)
        let sung = CGColor(gray: 0, alpha: 1), waiting = CGColor(gray: 0, alpha: unsung)
        edge.colors = layout.isRightToLeft ? [waiting, waiting, sung, sung] : [sung, sung, waiting, waiting]
        edge.startPoint = CGPoint(x: 0, y: 0.5)
        edge.endPoint = CGPoint(x: 1, y: 0.5)
        for row in rows { layer.addSublayer(row) }
    }

    func show(_ place: LyricWipeEdge) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (row, fill) in zip(rows, layout.fills(for: place)) {
            if case .edge(let x) = fill {
                let soft = layout.softEdge(at: x)
                edge.frame = row.bounds
                edge.locations = [0, soft.lowerBound, soft.upperBound, 1].map { NSNumber(value: Double($0)) }
                if row.mask !== edge { row.mask = edge }
                row.opacity = 1
            } else {
                if row.mask != nil { row.mask = nil }
                row.opacity = fill == .sung ? 1 : Float(unsung)
            }
        }
        CATransaction.commit()
    }

    private static func picture(of row: Int, in layout: LyricWipeLayout, frame: CGRect, scale: CGFloat) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: Int((frame.width * scale).rounded(.up)), height: Int((frame.height * scale).rounded(.up)),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -frame.minX, y: -frame.minY)
        #if canImport(UIKit)
        UIGraphicsPushContext(context)
        layout.draw(row: row)
        UIGraphicsPopContext()
        #else
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        layout.draw(row: row)
        NSGraphicsContext.restoreGraphicsState()
        #endif
        return context.makeImage()
    }
}
