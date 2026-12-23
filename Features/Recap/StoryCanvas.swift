#if canImport(UIKit)
import UIKit
typealias StoryFont = UIFont
#else
import AppKit
typealias StoryFont = NSFont
#endif

/// Drawing helper bound to one context whose y grows downward; every text call returns the next cursor position. Every
/// place is told from the left, as in English; for a language written from right to left the canvas turns the card over.
nonisolated final class StoryCanvas {

    enum Style {
        case caption
        case subtitle(CGFloat)
    }

    let context: CGContext
    let size: CGSize
    let scale: CGFloat
    let theme: StoryTheme
    let isRightToLeft: Bool

    /// Whether the app speaks a language written from right to left, such as Arabic.
    static let speaksRightToLeft = Bundle.main.preferredLocalizations.first.map {
        Locale.Language(identifier: $0).characterDirection == .rightToLeft
    } ?? false

    /// An opaque bitmap of `size` points at `scale`, drawn by `draw` into a canvas whose y grows downward, the same on
    /// iPhone, iPad and Mac.
    static func image(
        size: CGSize, scale: CGFloat, theme: StoryTheme, isRightToLeft: Bool = speaksRightToLeft, draw: (StoryCanvas) -> Void
    ) -> PlatformImage? {
        #if canImport(UIKit)
        let rendererFormat = UIGraphicsImageRendererFormat()
        rendererFormat.scale = scale
        rendererFormat.opaque = true
        return UIGraphicsImageRenderer(size: size, format: rendererFormat).image { context in
            draw(StoryCanvas(context: context.cgContext, size: size, scale: scale, theme: theme, isRightToLeft: isRightToLeft))
        }
        #else
        guard let context = CGContext(
            data: nil,
            width: Int(size.width * scale), height: Int(size.height * scale),
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw(StoryCanvas(context: context, size: size, scale: scale, theme: theme, isRightToLeft: isRightToLeft))
        NSGraphicsContext.restoreGraphicsState()
        guard let cgImage = context.makeImage() else { return nil }
        return NSImage(cgImage: cgImage, size: size)
        #endif
    }

    init(context: CGContext, size: CGSize, scale: CGFloat, theme: StoryTheme, isRightToLeft: Bool) {
        self.context = context
        self.size = size
        self.scale = scale
        self.theme = theme
        self.isRightToLeft = isRightToLeft
    }

    /// Where a rectangle told from the left stands on this card: as far from the right edge where the card is turned over.
    func placed(_ rect: CGRect) -> CGRect {
        guard isRightToLeft else { return rect }
        return CGRect(x: size.width - rect.maxX, y: rect.minY, width: rect.width, height: rect.height)
    }

    func drawBackground(backdrop: PlatformImage?) {
        let bounds = CGRect(origin: .zero, size: size)
        context.setFillColor(PlatformColor.black.cgColor)
        context.fill(bounds)

        let softened = backdrop.flatMap { Self.softened($0) }
        if let softened {
            context.saveGState()
            context.setAlpha(0.7)
            context.interpolationQuality = .high
            drawImageFill(softened, in: bounds.insetBy(dx: -40, dy: -40))
            context.restoreGState()
        }

        let colors = theme.gradientColors.map(\.cgColor) as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.55, 1]) {
            context.saveGState()
            context.setAlpha(softened == nil ? 1 : 0.72)
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            context.restoreGState()
        }

        let glowCenter = placed(CGRect(x: size.width * 0.82, y: size.height * 0.06, width: 0, height: 0)).origin
        let glowColors = [theme.accent.withAlphaComponent(0.32).cgColor, PlatformColor.clear.cgColor] as CFArray
        if let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glowColors, locations: [0, 1]) {
            context.drawRadialGradient(glow, startCenter: glowCenter, startRadius: 0, endCenter: glowCenter, endRadius: size.width * 0.6, options: [])
        }

        let shade = [PlatformColor.clear.cgColor, PlatformColor.black.withAlphaComponent(0.55).cgColor] as CFArray
        if let fade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: shade, locations: [0, 1]) {
            context.drawLinearGradient(fade, start: CGPoint(x: 0, y: size.height * 0.5), end: CGPoint(x: 0, y: size.height), options: [])
        }

        if let grain = Self.grain(width: Int(size.width * scale), height: Int(size.height * scale)) {
            context.draw(grain, in: bounds)
        }
    }

    /// The cover shrunk to a few pixels, so drawing it across the whole card smooths it into a soft wash of its
    /// colours, which is the blur without a filter pass.
    private static func softened(_ image: PlatformImage) -> CGImage? {
        guard let cgImage = image.cgImage else { return nil }
        let side = 10
        guard let small = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        small.interpolationQuality = .medium
        small.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
        return small.makeImage()
    }

    nonisolated(unsafe) private static let grainLayers: NSCache<NSString, CGImage> = NSCache()

    /// The grain tile repeated across a whole card at its pixel size, made once per size and kept, since tiling
    /// it at draw time costs more than everything else on the card.
    private static func grain(width: Int, height: Int) -> CGImage? {
        let key = "\(width)x\(height)" as NSString
        if let cached = grainLayers.object(forKey: key) { return cached }
        guard let tile = grainTile,
              let layer = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        layer.draw(tile, in: CGRect(x: 0, y: 0, width: tile.width, height: tile.height), byTiling: true)
        guard let image = layer.makeImage() else { return nil }
        grainLayers.setObject(image, forKey: key)
        return image
    }

    /// A fixed tile of faint white specks laid over every card like film grain, the same on every render.
    private static let grainTile: CGImage? = {
        let side = 96
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        var seed: UInt32 = 0x9E37_79B9
        for index in 0..<(side * side) {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let alpha = UInt8((seed >> 24) % 20)
            pixels[index * 4] = alpha
            pixels[index * 4 + 1] = alpha
            pixels[index * 4 + 2] = alpha
            pixels[index * 4 + 3] = alpha
        }
        return pixels.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )?.makeImage()
        }
    }()

    func drawWatermark(_ watermark: String, fontSize: CGFloat) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: Self.displayFont(size: fontSize),
            .foregroundColor: PlatformColor.white.withAlphaComponent(0.05),
        ]
        let text = watermark as NSString
        let textSize = text.size(withAttributes: attributes)
        context.saveGState()
        context.translateBy(x: isRightToLeft ? 28 : size.width - 28, y: size.height / 2 + 40)
        context.rotate(by: .pi / 2)
        text.draw(at: CGPoint(x: -textSize.width / 2, y: -textSize.height / 2), withAttributes: attributes)
        context.restoreGState()
    }

    private var footerRuleY: CGFloat { size.height - 52 }

    /// FLACCY and `corner` along the top, and `footer` under a rule along the bottom with the theme's sparkle.
    func drawChrome(corner: String, footer: String) {
        let margin = StoryCardRenderer.margin
        let room = size.width - margin * 2
        let name = SpacedType.fitting(["FLACCY"], in: room, look: .chrome)
        spaced("FLACCY", name, color: PlatformColor.white.withAlphaComponent(0.8), at: 26, x: margin, maxWidth: room)
        let cornerRoom = room - name.width(of: "FLACCY") - 16
        let cornerType = SpacedType.fitting([corner], in: cornerRoom, look: .chrome)
        let cornerWidth = min(cornerType.width(of: corner), cornerRoom)
        spaced(
            corner, cornerType, color: PlatformColor.white.withAlphaComponent(0.8),
            at: 26, x: size.width - margin - cornerWidth, maxWidth: cornerWidth
        )

        hairline(at: footerRuleY)
        let footerRoom = room - 12 - 10
        spaced(
            footer, .fitting([footer], in: footerRoom, look: .chrome), color: PlatformColor.white.withAlphaComponent(0.8),
            at: footerRuleY + 12, x: margin, maxWidth: footerRoom
        )
        drawSymbol(
            "sparkles", pointSize: 10, weight: .bold, tint: theme.accent,
            rect: CGRect(x: size.width - StoryCardRenderer.margin - 12, y: footerRuleY + 12, width: 12, height: 12)
        )
    }

    /// The expanded heavy face the big numbers and the year are set in.
    static func displayFont(size: CGFloat) -> StoryFont {
        StoryFont.systemFont(ofSize: size, weight: .black, width: .expanded)
    }

    /// Sets `string` in the display face at `size`, stepping the size down until it fits the width.
    @discardableResult
    func display(_ string: String, size fontSize: CGFloat, color: PlatformColor, at topY: CGFloat, x: CGFloat = StoryCardRenderer.margin, maxWidth: CGFloat? = nil) -> CGFloat {
        let width = maxWidth ?? (size.width - x - StoryCardRenderer.margin)
        let font = Self.fitting(string, in: width - 6, from: fontSize, step: 2, to: 12, font: Self.displayFont)
        return text(string, font: font, color: color, at: topY, x: x, maxWidth: width + 12)
    }

    /// Sets one line of `string`, stepping the size down to `smallest` where it is too long for the width, since a picture
    /// once shared cannot be widened to read the rest.
    @discardableResult
    func line(
        _ string: String, size fontSize: CGFloat, weight: StoryFont.Weight, color: PlatformColor, at topY: CGFloat,
        x: CGFloat = StoryCardRenderer.margin, maxWidth: CGFloat? = nil, smallest: CGFloat = 9
    ) -> CGFloat {
        let width = maxWidth ?? (size.width - x - StoryCardRenderer.margin)
        let font = Self.fitting(string, in: width, from: fontSize, step: 0.5, to: smallest) { .systemFont(ofSize: $0, weight: weight) }
        return text(string, font: font, color: color, at: topY, x: x, maxWidth: width + 1)
    }

    /// Sets the first of `wordings`, the fullest first, that one line holds without going under `smallest`, or the last
    /// one where none does.
    @discardableResult
    func line(
        oneOf wordings: [String], size fontSize: CGFloat, weight: StoryFont.Weight, color: PlatformColor, at topY: CGFloat,
        x: CGFloat, maxWidth: CGFloat, smallest: CGFloat
    ) -> CGFloat {
        let font = StoryFont.systemFont(ofSize: smallest, weight: weight)
        let whole = wordings.first { ($0 as NSString).size(withAttributes: [.font: font]).width <= maxWidth }
        return line(whole ?? wordings.last ?? "", size: fontSize, weight: weight, color: color, at: topY, x: x, maxWidth: maxWidth)
    }

    /// The font of the largest size from `size` down to `least` that sets `string` on one line.
    private static func fitting(
        _ string: String, in width: CGFloat, from size: CGFloat, step: CGFloat, to least: CGFloat, font: (CGFloat) -> StoryFont
    ) -> StoryFont {
        var points = size
        while points > least, (string as NSString).size(withAttributes: [.font: font(points)]).width > width { points -= step }
        return font(points)
    }

    /// Sets words in the spaced capitals of the captions and the chrome, on a second line where one cannot hold them.
    @discardableResult
    private func spaced(
        _ string: String, _ type: SpacedType, color: PlatformColor, at topY: CGFloat, x: CGFloat, maxWidth: CGFloat
    ) -> CGFloat {
        let kern = type.spacing(of: string)
        return text(string, font: type.font, color: color, at: topY, x: x, maxWidth: maxWidth + kern + 1, lines: type.lines, kern: kern)
    }

    /// One of the captions that belong together, `group`, all of them in the type the longest one needs.
    func caption(_ string: String, of group: [String], at topY: CGFloat, x: CGFloat, width: CGFloat) -> CGFloat {
        spaced(
            string, .fitting(group, in: width, look: .caption), color: PlatformColor.white.withAlphaComponent(0.65),
            at: topY, x: x, maxWidth: width
        )
    }

    /// The headings of columns that stand side by side at `x`. Answers where the columns under them begin.
    func captions(_ strings: [String], at topY: CGFloat, x: [CGFloat], width: CGFloat) -> CGFloat {
        zip(strings, x).map { caption($0, of: strings, at: topY, x: $1, width: width) }.max() ?? topY
    }

    @discardableResult
    func text(
        _ string: String, font: StoryFont, color: PlatformColor, at topY: CGFloat,
        x: CGFloat = StoryCardRenderer.margin, maxWidth: CGFloat? = nil,
        lines: Int = 1, kern: CGFloat = 0
    ) -> CGFloat {
        let width = maxWidth ?? (size.width - x - StoryCardRenderer.margin)
        let paragraph = NSParagraphStyle.endingLinesLikeALabel()
        paragraph.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
        paragraph.alignment = isRightToLeft ? .right : .left
        var attributes = SpacedType.attributes(font, kern: kern)
        attributes[.foregroundColor] = color
        attributes[.paragraphStyle] = paragraph
        let attributed = NSAttributedString(string: string, attributes: attributes)
        let bounding = attributed.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], context: nil
        )
        let lineHeight = font.ascender - font.descender + font.leading
        let height = min(ceil(bounding.height), lineHeight * CGFloat(lines) + 2)
        attributed.draw(
            with: placed(CGRect(x: x, y: topY, width: width, height: height)),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil
        )
        return topY + height
    }

    @discardableResult
    func text(_ string: String, style: Style, at topY: CGFloat, x: CGFloat = StoryCardRenderer.margin, maxWidth: CGFloat? = nil) -> CGFloat {
        switch style {
        case .caption:
            return caption(string, of: [string], at: topY, x: x, width: maxWidth ?? (size.width - x - StoryCardRenderer.margin))
        case .subtitle(let fontSize):
            return line(
                string, size: fontSize, weight: .semibold, color: PlatformColor.white.withAlphaComponent(0.6),
                at: topY, x: x, maxWidth: maxWidth
            )
        }
    }

    func hairline(at y: CGFloat) {
        context.setFillColor(PlatformColor.white.withAlphaComponent(0.16).cgColor)
        context.fill(CGRect(x: StoryCardRenderer.margin, y: y, width: size.width - StoryCardRenderer.margin * 2, height: 0.5))
    }

    /// The rule under a list, which the footer's own rule stands in for where the list comes down to it.
    func closingHairline(at y: CGFloat) {
        guard footerRuleY - y > 10 else { return }
        hairline(at: y)
    }

    func statTable(_ rows: [(caption: String, value: String)], at topY: CGFloat) -> CGFloat {
        var y = topY
        let valueFont = Self.displayFont(size: 19)
        for row in rows {
            hairline(at: y)
            y += 9
            let valueWidth = (row.value as NSString).size(withAttributes: [.font: valueFont]).width
            let rowHeight = valueFont.ascender - valueFont.descender
            let room = size.width - StoryCardRenderer.margin * 2 - valueWidth - 12
            let type = SpacedType.fitting([row.caption], in: room, look: .tableCaption)
            spaced(
                row.caption, type, color: PlatformColor.white.withAlphaComponent(0.55),
                at: y + (rowHeight - type.font.ascender + type.font.descender) / 2, x: StoryCardRenderer.margin, maxWidth: room
            )
            text(row.value, font: valueFont, color: theme.accent, at: y, x: size.width - StoryCardRenderer.margin - valueWidth - 2, maxWidth: valueWidth + 2)
            y += rowHeight + 9
        }
        hairline(at: y)
        return y + 1
    }

    /// Two columns of big numbers with their captions underneath, for the Numbers card.
    func statGrid(_ cells: [(caption: String, value: String)], at topY: CGFloat) -> CGFloat {
        let columnWidth = (size.width - StoryCardRenderer.margin * 2 - 16) / 2
        var y = topY
        for start in stride(from: 0, to: cells.count, by: 2) {
            hairline(at: y)
            y += 10
            var rowBottom = y
            for (offset, cell) in cells[start..<min(start + 2, cells.count)].enumerated() {
                let x = StoryCardRenderer.margin + CGFloat(offset) * (columnWidth + 16)
                let valueBottom = display(cell.value, size: 26, color: theme.accent, at: y, x: x, maxWidth: columnWidth)
                let type = SpacedType.fitting([cell.caption], in: columnWidth, look: .gridCaption)
                rowBottom = max(rowBottom, spaced(
                    cell.caption, type, color: PlatformColor.white.withAlphaComponent(0.6),
                    at: valueBottom + 1, x: x, maxWidth: columnWidth
                ))
            }
            y = rowBottom + 10
        }
        hairline(at: y)
        return y + 1
    }

    /// A bar for each month of the year, scaled to the busiest one, which is drawn solid.
    func monthChart(_ months: [Int], at topY: CGFloat, height: CGFloat) -> CGFloat {
        let width = size.width - StoryCardRenderer.margin * 2
        let count = max(months.count, 1)
        let gap: CGFloat = 5
        let barWidth = (width - gap * CGFloat(count - 1)) / CGFloat(count)
        let peak = max(months.max() ?? 0, 1)
        let peakIndex = months.firstIndex(of: peak)
        let symbols = Calendar.listening.veryShortStandaloneMonthSymbols
        let labelFont = StoryFont.systemFont(ofSize: 9, weight: .bold)
        for (index, plays) in months.enumerated() {
            let x = StoryCardRenderer.margin + CGFloat(index) * (barWidth + gap)
            let track = placed(CGRect(x: x, y: topY, width: barWidth, height: height))
            context.addPath(CGPath(roundedRect: track, cornerWidth: 3, cornerHeight: 3, transform: nil))
            context.setFillColor(PlatformColor.white.withAlphaComponent(0.06).cgColor)
            context.fillPath()
            let barHeight = max(plays > 0 ? 3 : 0, height * CGFloat(plays) / CGFloat(peak))
            if barHeight > 0 {
                let bar = placed(CGRect(x: x, y: topY + height - barHeight, width: barWidth, height: barHeight))
                context.addPath(CGPath(roundedRect: bar, cornerWidth: min(3, barHeight / 2), cornerHeight: min(3, barHeight / 2), transform: nil))
                context.setFillColor(theme.accent.withAlphaComponent(index == peakIndex ? 1 : 0.42).cgColor)
                context.fillPath()
            }
            let label = symbols.indices.contains(index) ? symbols[index] : ""
            let labelWidth = (label as NSString).size(withAttributes: [.font: labelFont]).width
            text(
                label, font: labelFont,
                color: PlatformColor.white.withAlphaComponent(index == peakIndex ? 0.95 : 0.45),
                at: topY + height + 5, x: x + (barWidth - labelWidth) / 2, maxWidth: barWidth + 6
            )
        }
        return topY + height + 5 + labelFont.ascender - labelFont.descender
    }

    /// One fact beside its symbol, a little smaller where that keeps it on one line, else on two, with no number parted
    /// from the word it counts.
    func factRow(symbol: String, text fact: String, topY: CGFloat) -> CGFloat {
        let string = fact.replacing(#/(\d) /#) { "\($0.output.1)\u{00A0}" }
        let textX = StoryCardRenderer.margin + 22
        let width = size.width - textX - StoryCardRenderer.margin
        let font = Self.fitting(string, in: width, from: 14, step: 0.5, to: 12) { .systemFont(ofSize: $0, weight: .semibold) }
        drawSymbol(
            symbol, pointSize: 12, weight: .semibold, tint: theme.accent,
            rect: CGRect(x: StoryCardRenderer.margin, y: topY + 1, width: 14, height: 14)
        )
        return text(
            string, font: font, color: PlatformColor.white.withAlphaComponent(0.88), at: topY, x: textX, maxWidth: width, lines: 2
        )
    }

    func rankedRow(rank: Int, entry: (title: String, subtitle: String?, plays: Int), art: PlatformImage?, share: CGFloat, topY: CGFloat) -> CGFloat {
        let rowHeight: CGFloat = 34
        text(rank.formatted(), font: Self.displayFont(size: 15), color: theme.accent, at: topY + 8, x: StoryCardRenderer.margin)
        drawTile(
            image: art, name: entry.title,
            rect: CGRect(x: StoryCardRenderer.margin + 26, y: topY, width: rowHeight, height: rowHeight),
            cornerRadius: 8, monogramFontSize: 15
        )
        let playsText = RecapFormat.compact(entry.plays)
        let playsFont = StoryFont.systemFont(ofSize: 13, weight: .semibold)
        let playsWidth = (playsText as NSString).size(withAttributes: [.font: playsFont]).width
        let textX = StoryCardRenderer.margin + 26 + rowHeight + 10
        let textWidth = size.width - textX - StoryCardRenderer.margin - playsWidth - 10
        var textY = topY + (entry.subtitle == nil ? 6 : 0)
        textY = line(entry.title, size: 16, weight: .bold, color: .white, at: textY, x: textX, maxWidth: textWidth, smallest: 13) + 1
        if let subtitle = entry.subtitle {
            textY = text(subtitle, style: .subtitle(12), at: textY, x: textX, maxWidth: textWidth)
        }
        let barY = max(textY + 3, topY + rowHeight - 2)
        context.setFillColor(PlatformColor.white.withAlphaComponent(0.08).cgColor)
        context.fill(placed(CGRect(x: textX, y: barY, width: textWidth, height: 2)))
        context.setFillColor(theme.accent.withAlphaComponent(0.75).cgColor)
        context.fill(placed(CGRect(x: textX, y: barY, width: textWidth * min(1, max(0.04, share)), height: 2)))
        text(playsText, font: playsFont, color: PlatformColor.white.withAlphaComponent(0.6), at: topY + 9, x: size.width - StoryCardRenderer.margin - playsWidth, maxWidth: playsWidth + 1)
        return max(topY + rowHeight, barY + 2)
    }

    func miniList(_ entries: [(name: String, plays: Int)], x: CGFloat, topY: CGFloat, width: CGFloat, compact: Bool) -> CGFloat {
        var y = topY + (compact ? 7 : 9)
        for (index, entry) in entries.prefix(5).enumerated() {
            let playsText = RecapFormat.compact(entry.plays)
            let playsFont = StoryFont.systemFont(ofSize: 11, weight: .semibold)
            let playsWidth = (playsText as NSString).size(withAttributes: [.font: playsFont]).width
            text((index + 1).formatted(), font: .systemFont(ofSize: 12, weight: .heavy), color: theme.accent, at: y, x: x)
            let nameBottom = line(
                entry.name, size: 13, weight: .bold, color: .white,
                at: y, x: x + 16, maxWidth: width - 16 - playsWidth - 6, smallest: 10.5
            )
            text(playsText, font: playsFont, color: PlatformColor.white.withAlphaComponent(0.5), at: y + 1.5, x: x + width - playsWidth, maxWidth: playsWidth + 1)
            y = nameBottom + (compact ? 5 : 7)
        }
        return y
    }

    func drawPersonaPill(_ persona: String, x: CGFloat, topY: CGFloat) {
        let font = StoryFont.systemFont(ofSize: 14, weight: .bold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: PlatformColor.white]
        let label = RecapPersona.title(for: persona) as NSString
        let labelSize = label.size(withAttributes: attributes)
        let pill = CGRect(x: x, y: topY, width: 16 + 15 + 7 + labelSize.width + 16, height: 34)
        let path = CGPath(roundedRect: placed(pill), cornerWidth: 17, cornerHeight: 17, transform: nil)
        context.addPath(path)
        context.setFillColor(theme.accent.withAlphaComponent(0.18).cgColor)
        context.fillPath()
        context.addPath(path)
        context.setStrokeColor(theme.accent.withAlphaComponent(0.6).cgColor)
        context.setLineWidth(0.75)
        context.strokePath()
        drawSymbol(
            RecapPersona.symbol(for: persona), pointSize: 13, weight: .semibold, tint: theme.accent,
            rect: CGRect(x: pill.minX + 16, y: pill.midY - 7.5, width: 15, height: 15)
        )
        let labelRect = CGRect(origin: CGPoint(x: pill.minX + 16 + 15 + 7, y: pill.midY - labelSize.height / 2), size: labelSize)
        label.draw(at: placed(labelRect).origin, withAttributes: attributes)
    }

    func drawCollage(artwork: StoryArtwork, albums: [ChartAlbum], side: CGFloat, x: CGFloat, y: CGFloat) {
        let container = placed(CGRect(x: x, y: y, width: side, height: side))
        dropShadow(behind: container, radius: 18)
        context.saveGState()
        context.addPath(CGPath(roundedRect: container, cornerWidth: 18, cornerHeight: 18, transform: nil))
        context.clip()
        if albums.count <= 1 {
            if let cgImage = artwork.collage.first??.cgImage {
                drawImageFill(cgImage, in: container)
            } else {
                drawMonogram(name: albums.first?.name ?? "", rect: container, fontSize: side * 0.42)
            }
            context.restoreGState()
            strokeRounded(container, radius: 18)
            return
        }
        let gap: CGFloat = 2
        let tileSide = (side - gap) / 2
        for index in 0..<4 {
            let tile = placed(CGRect(
                x: x + CGFloat(index % 2) * (tileSide + gap), y: y + CGFloat(index / 2) * (tileSide + gap),
                width: tileSide, height: tileSide
            ))
            if index < artwork.collage.count, let image = artwork.collage[index], let cgImage = image.cgImage {
                drawImageFill(cgImage, in: tile)
            } else if index < albums.count {
                drawMonogram(name: albums[index].name, rect: tile, fontSize: 26)
            } else {
                context.setFillColor(PlatformColor.white.withAlphaComponent(0.06).cgColor)
                context.fill(tile)
            }
        }
        context.restoreGState()
        strokeRounded(container, radius: 18)
    }

    func drawTile(image: PlatformImage?, name: String, rect: CGRect, cornerRadius: CGFloat, monogramFontSize: CGFloat, glows: Bool = false) {
        let rect = placed(rect)
        if glows {
            context.saveGState()
            context.setShadow(offset: .zero, blur: 34, color: theme.accent.withAlphaComponent(0.6).cgColor)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
            context.setFillColor(PlatformColor.black.cgColor)
            context.fillPath()
            context.restoreGState()
        }
        context.saveGState()
        context.addPath(CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
        context.clip()
        if let cgImage = image?.cgImage {
            drawImageFill(cgImage, in: rect)
        } else {
            context.setFillColor(PlatformColor.black.withAlphaComponent(0.35).cgColor)
            context.fill(rect)
            drawMonogram(name: name, rect: rect, fontSize: monogramFontSize)
        }
        context.restoreGState()
        strokeRounded(rect, radius: cornerRadius)
    }

    private func dropShadow(behind rect: CGRect, radius: CGFloat) {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: 10), blur: 26, color: PlatformColor.black.withAlphaComponent(0.55).cgColor)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.setFillColor(PlatformColor.black.cgColor)
        context.fillPath()
        context.restoreGState()
    }

    private func strokeRounded(_ rect: CGRect, radius: CGFloat) {
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.setStrokeColor(PlatformColor.white.withAlphaComponent(0.22).cgColor)
        context.setLineWidth(0.5)
        context.strokePath()
    }

    private func drawMonogram(name: String, rect: CGRect, fontSize: CGFloat) {
        context.setFillColor(theme.accent.withAlphaComponent(0.18).cgColor)
        context.fill(rect)
        let initial = name.first.map(String.init)?.uppercased() ?? "♪"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: Self.displayFont(size: fontSize),
            .foregroundColor: theme.accent.withAlphaComponent(0.9),
        ]
        let text = initial as NSString
        let textSize = text.size(withAttributes: attributes)
        text.draw(at: CGPoint(x: rect.midX - textSize.width / 2, y: rect.midY - textSize.height / 2), withAttributes: attributes)
    }

    /// Draws `image` to cover `rect`, cropping the overflow, upright in this downward-growing context.
    private func drawImageFill(_ image: CGImage, in rect: CGRect) {
        let imageSize = CGSize(width: image.width, height: image.height)
        let fill = max(rect.width / imageSize.width, rect.height / imageSize.height)
        let drawSize = CGSize(width: imageSize.width * fill, height: imageSize.height * fill)
        let drawRect = CGRect(x: rect.midX - drawSize.width / 2, y: rect.midY - drawSize.height / 2, width: drawSize.width, height: drawSize.height)
        context.saveGState()
        context.clip(to: rect)
        context.translateBy(x: 0, y: drawRect.maxY + drawRect.minY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: drawRect)
        context.restoreGState()
    }

    func drawSymbol(_ name: String, pointSize: CGFloat, weight: StoryFont.Weight, tint: PlatformColor, rect: CGRect) {
        let rect = placed(rect)
        #if canImport(UIKit)
        let configuration = UIImage.SymbolConfiguration(pointSize: pointSize, weight: Self.symbolWeight(weight))
        guard let symbol = UIImage(systemName: name, withConfiguration: configuration)?.withTintColor(tint, renderingMode: .alwaysOriginal) else { return }
        let fit = min(rect.width / symbol.size.width, rect.height / symbol.size.height)
        let drawSize = CGSize(width: symbol.size.width * fit, height: symbol.size.height * fit)
        symbol.draw(in: CGRect(x: rect.midX - drawSize.width / 2, y: rect.midY - drawSize.height / 2, width: drawSize.width, height: drawSize.height))
        #else
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight).applying(.init(paletteColors: [tint]))
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration),
              let cgImage = symbol.cgImage else { return }
        let imageSize = CGSize(width: cgImage.width, height: cgImage.height)
        let fit = min(rect.width / imageSize.width, rect.height / imageSize.height)
        let drawSize = CGSize(width: imageSize.width * fit, height: imageSize.height * fit)
        let drawRect = CGRect(x: rect.midX - drawSize.width / 2, y: rect.midY - drawSize.height / 2, width: drawSize.width, height: drawSize.height)
        context.saveGState()
        context.translateBy(x: 0, y: drawRect.maxY + drawRect.minY)
        context.scaleBy(x: 1, y: -1)
        context.draw(cgImage, in: drawRect)
        context.restoreGState()
        #endif
    }

    #if canImport(UIKit)
    private static func symbolWeight(_ weight: UIFont.Weight) -> UIImage.SymbolWeight {
        switch weight {
        case .bold: .bold
        case .heavy: .heavy
        case .semibold: .semibold
        default: .regular
        }
    }
    #endif
}
