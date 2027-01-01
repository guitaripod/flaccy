import AVFoundation
import FlaccyCore
import UIKit

/// Draws the floating picture, on the processor alone, because an app out of sight may not use the graphics chip. It belongs to
/// the one compositor that made it and is used on that one's queue only.
nonisolated final class TVFloatingPainter {

    private struct Words {
        let texts: [NSAttributedString]
        let quiet: [Bool]
        let layout: TVFloatingLayout
        var pictures: [Int: UIImage] = [:]
    }

    private static let size = TVFloatingLayout.size
    private static let room = size.width - TVFloatingLayout.side * 2
    private static let ground = UIColor(red: 0.035, green: 0.035, blue: 0.055, alpha: 1)
    private static let ink = UIColor.white

    let film: TVFloatingFilm
    private var words: Words?
    private lazy var ground = Self.ground(film.lights)
    private lazy var card = Self.picture(of: film)

    init(_ film: TVFloatingFilm) {
        self.film = film
        words = film.document.map(Self.measure)
    }

    /// Writes the colours as the app has them: converted to a video's own, a ground this dark comes out grey.
    func paint(_ moment: TVFloatingFilm.Moment, into buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: CVPixelBufferGetBaseAddress(buffer), width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { return }
        context.translateBy(x: 0, y: CGFloat(CVPixelBufferGetHeight(buffer)))
        context.scaleBy(x: CGFloat(CVPixelBufferGetWidth(buffer)) / Self.size.width, y: -CGFloat(CVPixelBufferGetHeight(buffer)) / Self.size.height)
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        ground.draw(at: .zero, blendMode: .copy, alpha: 1)
        paint(moment)
    }

    private func paint(_ moment: TVFloatingFilm.Moment) {
        let share = TVFloatingLayout.eased(moment.share)
        switch (moment.before, moment.now) {
        case (nil, .card), (.card, .card): card.draw(at: .zero)
        case (nil, .words(let primary, let sung)): paintWords((primary, sung), from: (primary, sung), share: 1)
        case (.card, .words(let primary, let sung)):
            card.draw(at: .zero, blendMode: .normal, alpha: 1 - share)
            paintWords((primary, sung), from: (primary, sung), share: 1, strength: share)
        case (.words(let primary, let sung), .card):
            paintWords((primary, sung), from: (primary, sung), share: 1, strength: 1 - share)
            card.draw(at: .zero, blendMode: .normal, alpha: share)
        case (.words(let oldPrimary, let oldSung), .words(let primary, let sung)):
            paintWords((primary, sung), from: (oldPrimary, oldSung), share: share)
        }
    }

    private func paintWords(
        _ now: (primary: Int, sung: Set<Int>), from before: (primary: Int, sung: Set<Int>), share: Double, strength: Double = 1
    ) {
        guard let layout = words?.layout, let quiet = words?.quiet else { return }
        let start = layout.offset(singing: before.primary), end = layout.offset(singing: now.primary)
        let offset = start + (end - start) * share
        let seen = layout.visible(at: offset)
        for index in seen {
            let old = layout.strength(of: index, sung: before.sung, primary: before.primary, at: offset)
            let new = layout.strength(of: index, sung: now.sung, primary: now.primary, at: offset)
            let alpha = (old + (new - old) * share) * strength * (quiet[index] ? 0.8 : 1)
            guard alpha > 0.01 else { continue }
            picture(of: index)?.draw(at: CGPoint(x: TVFloatingLayout.side, y: (layout.tops[index] - offset).rounded()), blendMode: .normal, alpha: alpha)
        }
        let kept = (words?.pictures ?? [:]).filter { seen.contains($0.key) }
        words?.pictures = kept
    }

    /// A line's own picture, kept for as long as the line is in sight.
    private func picture(of index: Int) -> UIImage? {
        if let made = words?.pictures[index] { return made }
        guard let words, words.texts.indices.contains(index) else { return nil }
        let size = CGSize(width: Self.room, height: words.layout.heights[index])
        let made = Self.image(size, isOpaque: false) { words.texts[index].draw(with: CGRect(origin: .zero, size: size), options: Self.drawing, context: nil) }
        self.words?.pictures[index] = made
        return made
    }

    private static let drawing: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]

    private static func measure(_ document: LyricsDocument) -> Words {
        let texts = document.lines.map { fitted($0.isInterlude ? "• • •" : $0.text, sizes: [84, 72, 60, 50], height: size.height * 0.62) }
        return Words(texts: texts, quiet: document.lines.map(\.background), layout: TVFloatingLayout(heights: texts.map(height)))
    }

    private static func height(_ text: NSAttributedString) -> CGFloat {
        text.boundingRect(with: CGSize(width: room, height: .greatestFiniteMagnitude), options: drawing, context: nil).height.rounded(.up)
    }

    /// `text` in the largest of `sizes` that keeps it within `height`.
    private static func fitted(_ text: String, sizes: [CGFloat], height most: CGFloat) -> NSAttributedString {
        let made = sizes.lazy.map { written(text, size: $0, weight: .bold) }
        return made.first { height($0) <= most } ?? written(text, size: sizes.last ?? 50, weight: .bold)
    }

    private static func written(_ text: String, size: CGFloat, weight: UIFont.Weight, color: UIColor = ink, alignment: NSTextAlignment = .center) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakStrategy = .standard
        return NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: style])
    }

    private static func image(_ size: CGSize, isOpaque: Bool, draw: () -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = isOpaque
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in draw() }
    }

    private static func picture(of card: TVFloatingFilm) -> UIImage {
        image(size, isOpaque: false) {
            let side: CGFloat = card.cover == nil ? 0 : 270
            let title = fitted(card.title, sizes: [84, 68, 54], height: 180)
            let lines = [title, written(card.artist, size: 56, weight: .medium, color: ink.withAlphaComponent(0.72))]
                + (card.note.map { [written($0, size: 44, weight: .medium, color: ink.withAlphaComponent(0.6))] } ?? [])
            let heights = lines.enumerated().map { min(height($1), $0 == 0 ? 180 : 110) }
            let gap: CGFloat = 12
            let total = side + (side > 0 ? 30 : 0) + heights.reduce(0, +) + gap * CGFloat(lines.count - 1)
            var top = max((size.height - total) / 2, 24)
            if let cover = card.cover {
                draw(cover, in: CGRect(x: (size.width - side) / 2, y: top, width: side, height: side))
                top += side + 30
            }
            for (line, height) in zip(lines, heights) {
                line.draw(with: CGRect(x: TVFloatingLayout.side, y: top, width: room, height: height), options: [drawing, .truncatesLastVisibleLine], context: nil)
                top += height + gap
            }
        }
    }

    /// Fills `box` with the middle of the cover, whatever its shape.
    private static func draw(_ cover: UIImage, in box: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), cover.size.width > 0, cover.size.height > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        UIBezierPath(roundedRect: box, cornerRadius: 20).addClip()
        let scale = max(box.width / cover.size.width, box.height / cover.size.height)
        let size = CGSize(width: cover.size.width * scale, height: cover.size.height * scale)
        cover.draw(in: CGRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height))
    }

    private static func ground(_ lights: [UIColor]) -> UIImage {
        image(size, isOpaque: true) {
            ground.setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            guard let first = lights.first, let last = lights.last else { return }
            light(first, share: 0.55, at: CGPoint(x: size.width * 0.2, y: size.height * 0.05))
            light(last, share: 0.4, at: CGPoint(x: size.width * 0.85, y: size.height))
        }
    }

    private static func light(_ color: UIColor, share: CGFloat, at centre: CGPoint) {
        let colors = [color.withAlphaComponent(share).cgColor, color.withAlphaComponent(share * 0.35).cgColor, color.withAlphaComponent(0).cgColor]
        guard let context = UIGraphicsGetCurrentContext(),
              let fade = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: [0, 0.45, 1])
        else { return }
        context.drawRadialGradient(fade, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: size.width * 0.7, options: [])
    }
}
