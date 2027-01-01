import CoreGraphics
import FlaccyCore
import Foundation

#if canImport(UIKit)
import UIKit

private typealias PlatformFont = UIFont
private typealias DrawingOptions = NSStringDrawingOptions
#else
import AppKit

private typealias PlatformFont = NSFont
private typealias DrawingOptions = NSString.DrawingOptions
#endif

/// Draws the floating lyrics, on the processor alone, because an iPhone or Apple TV app out of sight may not use the graphics
/// chip. Everything is measured in the layout's own pixels. It is used by the one that made it, on that one's queue only.
nonisolated final class FloatingLyricsPainter {

    private struct Words {
        let texts: [NSAttributedString]
        let quiet: [Bool]
        let layout: FloatingLyricsLayout
        var pictures: [Int: CGImage] = [:]
    }

    private static let width: CGFloat = FloatingLyricsLayout.width
    private static let side: CGFloat = FloatingLyricsLayout.side
    private static let room = width - side * 2
    private static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    let film: FloatingLyricsFilm
    private let height: CGFloat
    /// How many real pixels one of the layout's takes.
    private let scale: CGFloat
    private var words: Words?
    private(set) lazy var ground = makeGround()
    private lazy var card = makeCard()

    init(_ film: FloatingLyricsFilm, height: CGFloat = FloatingLyricsLayout.videoHeight, scale: CGFloat = 1) {
        self.film = film
        self.height = height
        self.scale = scale
        words = film.timeline.document.map { Self.measure($0, height: height) }
    }

    /// Draws a moment over the whole of `context`, whose size in pixels is the layout's times the scale.
    func paint(_ moment: FloatingLyricsTimeline.Moment, in context: CGContext, withGround: Bool) {
        context.saveGState()
        defer { context.restoreGState() }
        let bounds = CGRect(x: 0, y: 0, width: context.width, height: context.height)
        withGround ? context.draw(ground, in: bounds) : context.clear(bounds)
        context.scaleBy(x: bounds.width / Self.width, y: bounds.height / height)
        paint(moment, in: context)
    }

    private func paint(_ moment: FloatingLyricsTimeline.Moment, in context: CGContext) {
        let share = FloatingLyricsLayout.eased(moment.share)
        switch (moment.before, moment.now) {
        case (nil, .card), (.card, .card): paintCard(1, in: context)
        case (nil, .words(let primary, let sung)): paintWords((primary, sung), from: (primary, sung), share: 1, in: context)
        case (.card, .words(let primary, let sung)):
            paintCard(1 - share, in: context)
            paintWords((primary, sung), from: (primary, sung), share: 1, strength: share, in: context)
        case (.words(let primary, let sung), .card):
            paintWords((primary, sung), from: (primary, sung), share: 1, strength: 1 - share, in: context)
            paintCard(share, in: context)
        case (.words(let oldPrimary, let oldSung), .words(let primary, let sung)):
            paintWords((primary, sung), from: (oldPrimary, oldSung), share: share, in: context)
        }
    }

    private func paintCard(_ strength: Double, in context: CGContext) {
        put(card, at: .zero, size: CGSize(width: Self.width, height: height), strength: strength, in: context)
    }

    private func paintWords(
        _ now: (primary: Int, sung: Set<Int>), from before: (primary: Int, sung: Set<Int>), share: Double, strength: Double = 1, in context: CGContext
    ) {
        guard let layout = words?.layout, let quiet = words?.quiet else { return }
        let start = layout.offset(singing: before.primary), end = layout.offset(singing: now.primary)
        let offset = start + (end - start) * share
        let seen = layout.visible(at: offset)
        for index in seen {
            let old = layout.strength(of: index, sung: before.sung, primary: before.primary, at: offset)
            let new = layout.strength(of: index, sung: now.sung, primary: now.primary, at: offset)
            let strength = (old + (new - old) * share) * strength * (quiet[index] ? 0.8 : 1)
            guard strength > 0.01, let picture = picture(of: index) else { continue }
            let top = ((layout.tops[index] - offset) * scale).rounded() / scale
            put(picture, at: CGPoint(x: Self.side, y: top), size: CGSize(width: Self.room, height: layout.heights[index]), strength: strength, in: context)
        }
        let kept = (words?.pictures ?? [:]).filter { seen.contains($0.key) }
        words?.pictures = kept
    }

    /// Puts a picture with its top left corner at `point`, counted from the top as the layout does.
    private func put(_ picture: CGImage?, at point: CGPoint, size: CGSize, strength: Double, in context: CGContext) {
        guard let picture else { return }
        context.setAlpha(strength)
        context.draw(picture, in: CGRect(x: point.x, y: height - point.y - size.height, width: size.width, height: size.height))
    }

    /// A line's own picture, kept for as long as the line is in sight.
    private func picture(of index: Int) -> CGImage? {
        if let made = words?.pictures[index] { return made }
        guard let words, words.texts.indices.contains(index) else { return nil }
        let size = CGSize(width: Self.room, height: words.layout.heights[index])
        let made = image(size) { _ in words.texts[index].draw(with: CGRect(origin: .zero, size: size), options: Self.drawing, context: nil) }
        self.words?.pictures[index] = made
        return made
    }

    private static let drawing: DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]

    private static func measure(_ document: LyricsDocument, height: CGFloat) -> Words {
        let texts = document.lines.map {
            fitted($0.isInterlude ? "• • •" : $0.text, sizes: FloatingLyricsLayout.sizes, height: FloatingLyricsLayout.tallest(height: height))
        }
        return Words(
            texts: texts, quiet: document.lines.map(\.background), layout: FloatingLyricsLayout(heights: texts.map { Self.height($0) }, height: height)
        )
    }

    private static func height(_ text: NSAttributedString, width: CGFloat = room) -> CGFloat {
        text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: drawing, context: nil).height.rounded(.up)
    }

    /// `text` in the largest of `sizes` that keeps it within `height`.
    private static func fitted(
        _ text: String, sizes: [Double], height most: CGFloat, width: CGFloat = room, alignment: NSTextAlignment = .center
    ) -> NSAttributedString {
        let made = sizes.lazy.map { written(text, size: $0, weight: .bold, alignment: alignment) }
        return made.first { height($0, width: width) <= most } ?? written(text, size: sizes.last ?? 50, weight: .bold, alignment: alignment)
    }

    private static func written(
        _ text: String, size: CGFloat, weight: PlatformFont.Weight, strength: CGFloat = 1, alignment: NSTextAlignment = .center
    ) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakStrategy = .standard
        return NSAttributedString(string: text, attributes: [
            .font: PlatformFont.systemFont(ofSize: size, weight: weight), .foregroundColor: PlatformColor(white: 1, alpha: strength), .paragraphStyle: style,
        ])
    }

    /// A picture of `size` in the layout's pixels, drawn from the top down.
    private func image(_ size: CGSize, draw: (CGContext) -> Void) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: max(Int((size.width * scale).rounded()), 1), height: max(Int((size.height * scale).rounded()), 1), bitsPerComponent: 8,
            bytesPerRow: 0, space: Self.space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: CGFloat(context.width) / size.width, y: -CGFloat(context.height) / size.height)
        #if canImport(UIKit)
        UIGraphicsPushContext(context)
        draw(context)
        UIGraphicsPopContext()
        #else
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw(context)
        NSGraphicsContext.restoreGraphicsState()
        #endif
        return context.makeImage()
    }
}

nonisolated extension FloatingLyricsPainter {

    /// A song's name under its cover, or beside it in a window too flat for that.
    private func makeCard() -> CGImage? {
        image(CGSize(width: Self.width, height: height)) { context in
            height < 480 ? drawFlatCard(in: context) : drawTallCard(in: context)
        }
    }

    private func drawTallCard(in context: CGContext) {
        let side: CGFloat = film.cover == nil ? 0 : height * 0.375
        let title = Self.fitted(film.title, sizes: [84, 68, 54], height: height / 4)
        let lines = [title, Self.written(film.artist, size: 56, weight: .medium, strength: 0.72)]
            + (film.note.map { [Self.written($0, size: 44, weight: .medium, strength: 0.6)] } ?? [])
        let gap: CGFloat = side > 0 ? 30 : 0
        let total = side + gap + Self.heights(lines, width: Self.room).total
        var top = max((height - total) / 2, 24)
        if let cover = film.cover {
            Self.draw(cover, in: CGRect(x: (Self.width - side) / 2, y: top, width: side, height: side), of: context)
            top += side + gap
        }
        Self.draw(lines, in: CGRect(x: Self.side, y: top, width: Self.room, height: 0))
    }

    private func drawFlatCard(in context: CGContext) {
        let side: CGFloat = film.cover == nil ? 0 : height * 0.7
        let start = Self.side + side + (side > 0 ? 44 : 0)
        let width = Self.width - start - Self.side
        let title = Self.fitted(film.title, sizes: [72, 56, 44], height: height * 0.45, width: width, alignment: .natural)
        let isRoomy = height > 260
        let lines = [title, Self.written(film.artist, size: isRoomy ? 48 : 38, weight: .medium, strength: 0.72, alignment: .natural)]
            + (isRoomy ? film.note.map { [Self.written($0, size: 36, weight: .medium, strength: 0.6, alignment: .natural)] } ?? [] : [])
        if let cover = film.cover {
            Self.draw(cover, in: CGRect(x: Self.side, y: (height - side) / 2, width: side, height: side), of: context)
        }
        let top = max((height - Self.heights(lines, width: width).total) / 2, 8)
        Self.draw(lines, in: CGRect(x: start, y: top, width: width, height: 0))
    }

    private static let lineGap: CGFloat = 12

    private static func heights(_ lines: [NSAttributedString], width: CGFloat) -> (each: [CGFloat], total: CGFloat) {
        let each = lines.enumerated().map { min(height($1, width: width), $0 == 0 ? 200 : 110) }
        return (each, each.reduce(0, +) + lineGap * CGFloat(max(lines.count - 1, 0)))
    }

    private static func draw(_ lines: [NSAttributedString], in box: CGRect) {
        var top = box.minY
        for (line, height) in zip(lines, heights(lines, width: box.width).each) {
            line.draw(
                with: CGRect(x: box.minX, y: top, width: box.width, height: height), options: [drawing, .truncatesLastVisibleLine], context: nil
            )
            top += height + lineGap
        }
    }

    /// Fills `box` with the middle of the cover, whatever its shape.
    private static func draw(_ cover: CGImage, in box: CGRect, of context: CGContext) {
        guard cover.width > 0, cover.height > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.addPath(CGPath(roundedRect: box, cornerWidth: box.width * 0.075, cornerHeight: box.width * 0.075, transform: nil))
        context.clip()
        context.translateBy(x: box.midX, y: box.midY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        let scale = max(box.width / CGFloat(cover.width), box.height / CGFloat(cover.height))
        let size = CGSize(width: CGFloat(cover.width) * scale, height: CGFloat(cover.height) * scale)
        context.draw(cover, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
    }

    /// The dark ground with the two lights of the cover.
    private func makeGround() -> CGImage {
        let size = CGSize(width: Self.width, height: height)
        let made = image(size) { context in
            context.setFillColor(CGColor(colorSpace: Self.space, components: [0.035, 0.035, 0.055, 1]) ?? CGColor(gray: 0, alpha: 1))
            context.fill(CGRect(origin: .zero, size: size))
            guard let first = film.lights.first, let last = film.lights.last else { return }
            Self.light(first, share: 0.55, at: CGPoint(x: size.width * 0.2, y: size.height * 0.05), in: context)
            Self.light(last, share: 0.4, at: CGPoint(x: size.width * 0.85, y: size.height), in: context)
        }
        return made ?? Self.nothing
    }

    private static let nothing: CGImage = {
        let context = CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        )
        return context!.makeImage()!
    }()

    private static func light(_ color: PlatformColor, share: CGFloat, at centre: CGPoint, in context: CGContext) {
        let colors = [share, share * 0.35, 0].map { color.withAlphaComponent($0).cgColor }
        guard let fade = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 0.45, 1]) else { return }
        context.drawRadialGradient(fade, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: width * 0.7, options: [])
    }
}
