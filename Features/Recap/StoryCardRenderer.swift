#if canImport(UIKit)
import UIKit
private typealias StoryFont = UIFont
#else
import AppKit
private typealias StoryFont = NSFont
#endif

/// The Year in Music cards, drawn straight into a bitmap with CoreGraphics on iPhone, iPad and Mac from one layout, so
/// every card looks the same wherever it is made and an export can never come out blank. The canvas is 360 points
/// wide (360×640 for a story, 360×450 for a feed post) and renders at 3×. Each card sits on the year's top cover,
/// blurred and washed in the chosen theme, under a fine grain, with the year standing on its side as a watermark.
nonisolated enum StoryCardRenderer {

    static let margin: CGFloat = 30

    static func makeImage(
        slide: StorySlide, data: YearInMusicData, artwork: StoryArtwork,
        theme: StoryTheme, format: StoryFormat = .story, scale: CGFloat = 3
    ) -> PlatformImage? {
        let size = format.canvasSize
        #if canImport(UIKit)
        let rendererFormat = UIGraphicsImageRendererFormat()
        rendererFormat.scale = scale
        rendererFormat.opaque = true
        return UIGraphicsImageRenderer(size: size, format: rendererFormat).image { context in
            let canvas = Canvas(context: context.cgContext, size: size, scale: scale, theme: theme)
            draw(slide: slide, data: data, artwork: artwork, format: format, on: canvas)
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
        let canvas = Canvas(context: context, size: size, scale: scale, theme: theme)
        draw(slide: slide, data: data, artwork: artwork, format: format, on: canvas)
        NSGraphicsContext.restoreGraphicsState()
        guard let cgImage = context.makeImage() else { return nil }
        return NSImage(cgImage: cgImage, size: size)
        #endif
    }

    private static func draw(slide: StorySlide, data: YearInMusicData, artwork: StoryArtwork, format: StoryFormat, on canvas: Canvas) {
        canvas.drawBackground(backdrop: artwork.backdrop)
        canvas.drawWatermark(year: data.year, fontSize: format == .post ? 104 : 150)
        canvas.drawChrome(year: data.year)

        var cursor: CGFloat = format == .post ? 62 : 74
        switch slide {
        case .overview:
            drawOverview(canvas, data: data, artwork: artwork, cursor: &cursor)
        case .artists:
            drawRanked(
                canvas, caption: String(localized: "MY TOP ARTISTS"),
                entries: data.topArtists.map { ($0.name, nil, $0.playCount) },
                rowArt: artwork.artistRows,
                footnote: String(localized: "\(RecapFormat.count(data.distinctArtists)) artists this year"),
                totalPlays: data.totalPlays,
                cursor: &cursor
            )
        case .tracks:
            drawRanked(
                canvas, caption: String(localized: "MY TOP TRACKS"),
                entries: data.topTracks.map { ($0.name, $0.artistName, $0.playCount) },
                rowArt: artwork.trackRows,
                footnote: String(localized: "\(RecapFormat.count(data.distinctTracks)) tracks this year"),
                totalPlays: data.totalPlays,
                cursor: &cursor
            )
        case .numbers:
            drawNumbers(canvas, data: data, cursor: &cursor)
        case .poster:
            drawPoster(canvas, data: data, artwork: artwork, compact: format == .post, cursor: &cursor)
        }
    }

    private static func drawOverview(_ canvas: Canvas, data: YearInMusicData, artwork: StoryArtwork, cursor: inout CGFloat) {
        cursor = canvas.text(String(localized: "MY YEAR IN MUSIC"), style: .caption, at: cursor) + 2
        cursor = canvas.display(String(data.year), size: 96, color: .white, at: cursor) + 16

        let collageSide: CGFloat = 148
        canvas.drawCollage(artwork: artwork, albums: data.topAlbums, side: collageSide, x: margin, y: cursor)
        var highlightY = cursor + 6
        let highlightX = margin + collageSide + 18
        let highlightWidth = canvas.size.width - highlightX - margin
        if let topArtist = data.topArtists.first {
            highlightY = canvas.text(String(localized: "TOP ARTIST"), style: .caption, at: highlightY, x: highlightX) + 3
            highlightY = canvas.text(
                topArtist.name, font: .systemFont(ofSize: 21, weight: .heavy), color: .white,
                at: highlightY, x: highlightX, maxWidth: highlightWidth, lines: 2
            ) + 14
        }
        if let topTrack = data.topTracks.first {
            highlightY = canvas.text(String(localized: "TOP TRACK"), style: .caption, at: highlightY, x: highlightX) + 3
            highlightY = canvas.text(
                topTrack.name, font: .systemFont(ofSize: 16, weight: .heavy), color: .white,
                at: highlightY, x: highlightX, maxWidth: highlightWidth, lines: 2
            ) + 2
            canvas.text(topTrack.artistName, style: .subtitle(12), at: highlightY, x: highlightX, maxWidth: highlightWidth)
        }
        cursor += collageSide + 22

        cursor = canvas.statTable([
            (String(localized: "MINUTES LISTENED"), RecapFormat.count(data.totalMinutes)),
            (String(localized: "TRACKS PLAYED"), RecapFormat.count(data.totalPlays)),
            (String(localized: "ARTISTS"), RecapFormat.count(data.distinctArtists)),
        ], at: cursor) + 20
        canvas.drawPersonaPill(data.persona, x: margin, topY: cursor)
    }

    private static func drawRanked(
        _ canvas: Canvas, caption: String,
        entries: [(title: String, subtitle: String?, plays: Int)],
        rowArt: [PlatformImage?], footnote: String, totalPlays: Int, cursor: inout CGFloat
    ) {
        cursor = canvas.text(caption, style: .caption, at: cursor) + 18
        guard let first = entries.first else { return }

        let heroSide: CGFloat = 128
        canvas.drawTile(
            image: rowArt.first ?? nil, name: first.title,
            rect: CGRect(x: margin, y: cursor, width: heroSide, height: heroSide),
            cornerRadius: 20, monogramFontSize: heroSide * 0.42, glows: true
        )
        var blockY = cursor + 4
        let blockX = margin + heroSide + 18
        let blockWidth = canvas.size.width - blockX - margin
        blockY = canvas.display("#1", size: 22, color: canvas.theme.accent, at: blockY, x: blockX) + 2
        blockY = canvas.text(
            first.title, font: .systemFont(ofSize: 24, weight: .heavy), color: .white,
            at: blockY, x: blockX, maxWidth: blockWidth, lines: 3
        ) + 3
        if let subtitle = first.subtitle {
            blockY = canvas.text(subtitle, style: .subtitle(14), at: blockY, x: blockX, maxWidth: blockWidth) + 2
        }
        canvas.text(
            String(localized: "\(RecapFormat.count(first.plays)) plays"), font: .systemFont(ofSize: 13, weight: .bold),
            color: canvas.theme.accent, at: blockY + 4, x: blockX
        )
        cursor += heroSide + 22

        for (index, entry) in entries.dropFirst().prefix(4).enumerated() {
            canvas.hairline(at: cursor)
            cursor += 9
            let art = rowArt.indices.contains(index + 1) ? rowArt[index + 1] : nil
            let share = first.plays > 0 ? CGFloat(entry.plays) / CGFloat(first.plays) : 0
            cursor = canvas.rankedRow(rank: index + 2, entry: entry, art: art, share: share, topY: cursor) + 9
        }
        canvas.hairline(at: cursor)
        cursor += 18
        if entries.count > 1, first.plays < totalPlays, let percent = sharePercent(first.plays, of: totalPlays) {
            cursor = canvas.text(
                String(localized: "\(percent) of all my plays"), font: .systemFont(ofSize: 14, weight: .bold),
                color: .white, at: cursor
            ) + 3
        }
        canvas.text(footnote, style: .subtitle(13), at: cursor)
    }

    private static func drawNumbers(_ canvas: Canvas, data: YearInMusicData, cursor: inout CGFloat) {
        cursor = canvas.text(String(localized: "THE NUMBERS"), style: .caption, at: cursor) + 10
        cursor = canvas.display(RecapFormat.count(data.totalMinutes), size: 64, color: canvas.theme.accent, at: cursor) + 2
        cursor = canvas.text(String(localized: "MINUTES LISTENED"), style: .caption, at: cursor) + 22

        if data.monthlyPlays.contains(where: { $0 > 0 }) {
            cursor = canvas.text(String(localized: "MONTH BY MONTH"), style: .caption, at: cursor) + 10
            cursor = canvas.monthChart(data.monthlyPlays, at: cursor, height: 62) + 20
        }

        let lead = data.totalMinutes >= 1440
            ? (String(localized: "DAYS OF MUSIC"), daysOfMusic(minutes: data.totalMinutes))
            : (String(localized: "DIFFERENT TRACKS"), RecapFormat.count(data.distinctTracks))
        cursor = canvas.statGrid([
            lead,
            (String(localized: "TRACKS PLAYED"), RecapFormat.count(data.totalPlays)),
            (String(localized: "ARTISTS"), RecapFormat.count(data.distinctArtists)),
            (String(localized: "ALBUMS"), RecapFormat.count(data.distinctAlbums)),
        ], at: cursor) + 18

        if let peakDay = data.peakDay {
            cursor = canvas.factRow(
                symbol: "calendar",
                text: String(localized: "Biggest day: \(dayLabel(peakDay)) — \(RecapFormat.count(data.peakDayPlays)) plays"),
                topY: cursor
            ) + 9
        }
        if let peakHour = data.peakHour {
            cursor = canvas.factRow(symbol: "clock.fill", text: String(localized: "Power hour: \(hourLabel(peakHour))"), topY: cursor) + 9
        }
        if data.longestStreak > 1 {
            cursor = canvas.factRow(symbol: "flame.fill", text: String(localized: "Longest streak: \(data.longestStreak) days"), topY: cursor) + 9
        }
    }

    private static func drawPoster(_ canvas: Canvas, data: YearInMusicData, artwork: StoryArtwork, compact: Bool, cursor: inout CGFloat) {
        if !compact {
            cursor = canvas.text(String(localized: "MY YEAR IN MUSIC"), style: .caption, at: cursor) + 2
        }
        cursor = canvas.display(String(data.year), size: compact ? 40 : 52, color: .white, at: cursor) + (compact ? 10 : 14)

        let side: CGFloat = compact ? 86 : 104
        canvas.drawCollage(artwork: artwork, albums: data.topAlbums, side: side, x: margin, y: cursor)
        var statY = cursor + 2
        let statX = margin + side + 16
        statY = canvas.display(
            RecapFormat.count(data.totalMinutes), size: 30, color: canvas.theme.accent,
            at: statY, x: statX, maxWidth: canvas.size.width - statX - margin
        ) + 2
        statY = canvas.text(String(localized: "MINUTES LISTENED"), style: .caption, at: statY, x: statX) + 8
        canvas.text(
            String(localized: "\(RecapFormat.count(data.totalPlays)) plays · \(RecapFormat.count(data.distinctArtists)) artists"),
            style: .subtitle(13), at: statY, x: statX
        )
        cursor += side + (compact ? 12 : 16)

        canvas.hairline(at: cursor)
        cursor += compact ? 10 : 14

        let columnWidth = (canvas.size.width - margin * 2 - 18) / 2
        let listTop = cursor
        let leftBottom = canvas.miniList(
            caption: String(localized: "TOP ARTISTS"), entries: data.topArtists.map { ($0.name, $0.playCount) },
            x: margin, topY: listTop, width: columnWidth, compact: compact
        )
        let rightBottom = canvas.miniList(
            caption: String(localized: "TOP TRACKS"), entries: data.topTracks.map { ($0.name, $0.playCount) },
            x: margin + columnWidth + 18, topY: listTop, width: columnWidth, compact: compact
        )
        cursor = max(leftBottom, rightBottom) + (compact ? 10 : 14)

        canvas.hairline(at: cursor)
        cursor += compact ? 10 : 16

        if !compact {
            if let peakDay = data.peakDay {
                cursor = canvas.factRow(
                    symbol: "calendar",
                    text: String(localized: "Biggest day: \(dayLabel(peakDay)) — \(RecapFormat.count(data.peakDayPlays)) plays"),
                    topY: cursor
                ) + 7
            }
            if data.longestStreak > 1 {
                cursor = canvas.factRow(symbol: "flame.fill", text: String(localized: "Longest streak: \(data.longestStreak) days"), topY: cursor) + 7
            }
            cursor += 7
            canvas.drawPersonaPill(data.persona, x: margin, topY: cursor)
        }
    }

    /// The year's listening time in days, to one decimal place below ten days and whole above it.
    private static func daysOfMusic(minutes: Int) -> String {
        let days = Double(minutes) / 1440
        return days.formatted(.number.precision(.fractionLength(days < 10 ? 1 : 0)))
    }

    /// One play count as a whole percentage of the year, or nothing when it rounds below one percent.
    private static func sharePercent(_ plays: Int, of total: Int) -> String? {
        let share = Double(plays) / Double(total)
        guard share >= 0.005 else { return nil }
        return share.formatted(.percent.precision(.fractionLength(0)))
    }

    private static func dayLabel(_ day: Date) -> String {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMMd")
        return formatter.string(from: day)
    }

    private static func hourLabel(_ hour: Int) -> String {
        var components = DateComponents()
        components.hour = hour
        let date = Calendar.current.date(from: components) ?? Date(timeIntervalSince1970: 0)
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    /// Drawing helper bound to one context whose y grows downward; every text call returns the next cursor position.
    private final class Canvas {

        enum Style {
            case caption
            case subtitle(CGFloat)
        }

        let context: CGContext
        let size: CGSize
        let scale: CGFloat
        let theme: StoryTheme

        init(context: CGContext, size: CGSize, scale: CGFloat, theme: StoryTheme) {
            self.context = context
            self.size = size
            self.scale = scale
            self.theme = theme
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

            let glowCenter = CGPoint(x: size.width * 0.82, y: size.height * 0.06)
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

        func drawWatermark(year: Int, fontSize: CGFloat) {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: Self.displayFont(size: fontSize),
                .foregroundColor: PlatformColor.white.withAlphaComponent(0.05),
            ]
            let text = String(year) as NSString
            let textSize = text.size(withAttributes: attributes)
            context.saveGState()
            context.translateBy(x: size.width - 28, y: size.height / 2 + 40)
            context.rotate(by: .pi / 2)
            text.draw(at: CGPoint(x: -textSize.width / 2, y: -textSize.height / 2), withAttributes: attributes)
            context.restoreGState()
        }

        func drawChrome(year: Int) {
            chromeText("FLACCY", x: StoryCardRenderer.margin, topY: 26)
            let yearText = String(year)
            chromeText(yearText, x: size.width - StoryCardRenderer.margin - chromeWidth(yearText), topY: 26)

            let footerRuleY = size.height - 24 - 16 - 12
            hairline(at: footerRuleY)
            chromeText(String(localized: "YEAR IN MUSIC"), x: StoryCardRenderer.margin, topY: footerRuleY + 12)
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
            var points = fontSize
            var font = Self.displayFont(size: points)
            while points > 12, (string as NSString).size(withAttributes: [.font: font]).width > width - 6 {
                points -= 2
                font = Self.displayFont(size: points)
            }
            return text(string, font: font, color: color, at: topY, x: x, maxWidth: width + 12)
        }

        @discardableResult
        func text(
            _ string: String, font: StoryFont, color: PlatformColor, at topY: CGFloat,
            x: CGFloat = StoryCardRenderer.margin, maxWidth: CGFloat? = nil,
            lines: Int = 1, kern: CGFloat = 0
        ) -> CGFloat {
            let width = maxWidth ?? (size.width - x - StoryCardRenderer.margin)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
            let attributed = NSAttributedString(string: string, attributes: [
                .font: font, .foregroundColor: color, .kern: kern, .paragraphStyle: paragraph,
            ])
            let bounding = attributed.boundingRect(
                with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], context: nil
            )
            let lineHeight = font.ascender - font.descender + font.leading
            let height = min(ceil(bounding.height), lineHeight * CGFloat(lines) + 2)
            attributed.draw(
                with: CGRect(x: x, y: topY, width: width, height: height),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil
            )
            return topY + height
        }

        @discardableResult
        func text(_ string: String, style: Style, at topY: CGFloat, x: CGFloat = StoryCardRenderer.margin, maxWidth: CGFloat? = nil) -> CGFloat {
            switch style {
            case .caption:
                return text(
                    string, font: .systemFont(ofSize: 12, weight: .bold),
                    color: PlatformColor.white.withAlphaComponent(0.65), at: topY, x: x, maxWidth: maxWidth, kern: 2.2
                )
            case .subtitle(let fontSize):
                return text(
                    string, font: .systemFont(ofSize: fontSize, weight: .semibold),
                    color: PlatformColor.white.withAlphaComponent(0.6), at: topY, x: x, maxWidth: maxWidth
                )
            }
        }

        private func chromeText(_ string: String, x: CGFloat, topY: CGFloat) {
            text(string, font: .systemFont(ofSize: 11, weight: .heavy), color: PlatformColor.white.withAlphaComponent(0.8), at: topY, x: x, kern: 3)
        }

        private func chromeWidth(_ string: String) -> CGFloat {
            (string as NSString).size(withAttributes: [.font: StoryFont.systemFont(ofSize: 11, weight: .heavy), .kern: 3]).width
        }

        func hairline(at y: CGFloat, x: CGFloat = StoryCardRenderer.margin, width: CGFloat? = nil) {
            context.setFillColor(PlatformColor.white.withAlphaComponent(0.16).cgColor)
            context.fill(CGRect(x: x, y: y, width: width ?? (size.width - x - StoryCardRenderer.margin), height: 0.5))
        }

        func statTable(_ rows: [(caption: String, value: String)], at topY: CGFloat) -> CGFloat {
            var y = topY
            let captionFont = StoryFont.systemFont(ofSize: 11, weight: .bold)
            let valueFont = Self.displayFont(size: 19)
            for row in rows {
                hairline(at: y)
                y += 9
                let valueWidth = (row.value as NSString).size(withAttributes: [.font: valueFont]).width
                let rowHeight = valueFont.ascender - valueFont.descender
                text(
                    row.caption, font: captionFont, color: PlatformColor.white.withAlphaComponent(0.55),
                    at: y + (rowHeight - captionFont.ascender + captionFont.descender) / 2,
                    maxWidth: size.width - StoryCardRenderer.margin * 2 - valueWidth - 12, kern: 1.5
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
                    var cellY = display(cell.value, size: 26, color: theme.accent, at: y, x: x, maxWidth: columnWidth) + 1
                    cellY = text(
                        cell.caption, font: .systemFont(ofSize: 10, weight: .bold),
                        color: PlatformColor.white.withAlphaComponent(0.6), at: cellY, x: x, maxWidth: columnWidth, kern: 1.4
                    )
                    rowBottom = max(rowBottom, cellY)
                }
                y = rowBottom + 10
            }
            hairline(at: y)
            return y + 1
        }

        /// Twelve bars, January to December, scaled to the busiest month, which is drawn solid and named above its bar.
        func monthChart(_ months: [Int], at topY: CGFloat, height: CGFloat) -> CGFloat {
            let width = size.width - StoryCardRenderer.margin * 2
            let count = max(months.count, 1)
            let gap: CGFloat = 5
            let barWidth = (width - gap * CGFloat(count - 1)) / CGFloat(count)
            let peak = max(months.max() ?? 0, 1)
            let peakIndex = months.firstIndex(of: peak)
            let symbols = Calendar.current.veryShortStandaloneMonthSymbols
            let labelFont = StoryFont.systemFont(ofSize: 9, weight: .bold)
            for (index, plays) in months.enumerated() {
                let x = StoryCardRenderer.margin + CGFloat(index) * (barWidth + gap)
                let track = CGRect(x: x, y: topY, width: barWidth, height: height)
                context.addPath(CGPath(roundedRect: track, cornerWidth: 3, cornerHeight: 3, transform: nil))
                context.setFillColor(PlatformColor.white.withAlphaComponent(0.06).cgColor)
                context.fillPath()
                let barHeight = max(plays > 0 ? 3 : 0, height * CGFloat(plays) / CGFloat(peak))
                if barHeight > 0 {
                    let bar = CGRect(x: x, y: topY + height - barHeight, width: barWidth, height: barHeight)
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

        func factRow(symbol: String, text string: String, topY: CGFloat) -> CGFloat {
            drawSymbol(
                symbol, pointSize: 12, weight: .semibold, tint: theme.accent,
                rect: CGRect(x: StoryCardRenderer.margin, y: topY + 1, width: 14, height: 14)
            )
            return text(
                string, font: .systemFont(ofSize: 14, weight: .semibold),
                color: PlatformColor.white.withAlphaComponent(0.88), at: topY, x: StoryCardRenderer.margin + 22
            )
        }

        func rankedRow(rank: Int, entry: (title: String, subtitle: String?, plays: Int), art: PlatformImage?, share: CGFloat, topY: CGFloat) -> CGFloat {
            let rowHeight: CGFloat = 34
            text("\(rank)", font: Self.displayFont(size: 15), color: theme.accent, at: topY + 8, x: StoryCardRenderer.margin)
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
            textY = text(entry.title, font: .systemFont(ofSize: 16, weight: .bold), color: .white, at: textY, x: textX, maxWidth: textWidth) + 1
            if let subtitle = entry.subtitle {
                textY = text(subtitle, style: .subtitle(12), at: textY, x: textX, maxWidth: textWidth)
            }
            let barY = max(textY + 3, topY + rowHeight - 2)
            let barTrack = CGRect(x: textX, y: barY, width: textWidth, height: 2)
            context.setFillColor(PlatformColor.white.withAlphaComponent(0.08).cgColor)
            context.fill(barTrack)
            context.setFillColor(theme.accent.withAlphaComponent(0.75).cgColor)
            context.fill(CGRect(x: textX, y: barY, width: textWidth * min(1, max(0.04, share)), height: 2))
            text(playsText, font: playsFont, color: PlatformColor.white.withAlphaComponent(0.6), at: topY + 9, x: size.width - StoryCardRenderer.margin - playsWidth, maxWidth: playsWidth + 1)
            return max(topY + rowHeight, barY + 2)
        }

        func miniList(caption: String, entries: [(name: String, plays: Int)], x: CGFloat, topY: CGFloat, width: CGFloat, compact: Bool) -> CGFloat {
            var y = text(caption, style: .caption, at: topY, x: x, maxWidth: width) + (compact ? 7 : 9)
            for (index, entry) in entries.prefix(5).enumerated() {
                let playsText = RecapFormat.compact(entry.plays)
                let playsFont = StoryFont.systemFont(ofSize: 11, weight: .semibold)
                let playsWidth = (playsText as NSString).size(withAttributes: [.font: playsFont]).width
                text("\(index + 1)", font: .systemFont(ofSize: 12, weight: .heavy), color: theme.accent, at: y, x: x)
                let nameBottom = text(
                    entry.name, font: .systemFont(ofSize: 13, weight: .bold), color: .white,
                    at: y, x: x + 16, maxWidth: width - 16 - playsWidth - 6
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
            let path = CGPath(roundedRect: pill, cornerWidth: 17, cornerHeight: 17, transform: nil)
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
            label.draw(at: CGPoint(x: pill.minX + 16 + 15 + 7, y: pill.midY - labelSize.height / 2), withAttributes: attributes)
        }

        func drawCollage(artwork: StoryArtwork, albums: [ChartAlbum], side: CGFloat, x: CGFloat, y: CGFloat) {
            let container = CGRect(x: x, y: y, width: side, height: side)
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
                let tile = CGRect(
                    x: x + CGFloat(index % 2) * (tileSide + gap), y: y + CGFloat(index / 2) * (tileSide + gap),
                    width: tileSide, height: tileSide
                )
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
}
