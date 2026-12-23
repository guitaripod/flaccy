#if canImport(UIKit)
import UIKit
#else
import AppKit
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
        StoryCanvas.image(size: format.canvasSize, scale: scale, theme: theme) { canvas in
            draw(slide: slide, data: data, artwork: artwork, format: format, on: canvas)
        }
    }

    private static func draw(slide: StorySlide, data: YearInMusicData, artwork: StoryArtwork, format: StoryFormat, on canvas: StoryCanvas) {
        canvas.drawBackground(backdrop: artwork.backdrop)
        canvas.drawWatermark(yearText(data.year), fontSize: format == .post ? 104 : 150)
        canvas.drawChrome(corner: yearText(data.year), footer: String(localized: "YEAR IN MUSIC"))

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

    private static func drawOverview(_ canvas: StoryCanvas, data: YearInMusicData, artwork: StoryArtwork, cursor: inout CGFloat) {
        cursor = canvas.text(String(localized: "MY YEAR IN MUSIC"), style: .caption, at: cursor) + 2
        cursor = canvas.display(yearText(data.year), size: 96, color: .white, at: cursor) + 16

        let collageSide: CGFloat = 148
        canvas.drawCollage(artwork: artwork, albums: data.topAlbums, side: collageSide, x: margin, y: cursor)
        var highlightY = cursor + 6
        let highlightX = margin + collageSide + 18
        let highlightWidth = canvas.size.width - highlightX - margin
        let captions = [String(localized: "TOP ARTIST"), String(localized: "TOP TRACK")]
        if let topArtist = data.topArtists.first {
            highlightY = canvas.caption(captions[0], of: captions, at: highlightY, x: highlightX, width: highlightWidth) + 3
            highlightY = canvas.text(
                topArtist.name, font: .systemFont(ofSize: 21, weight: .heavy), color: .white,
                at: highlightY, x: highlightX, maxWidth: highlightWidth, lines: 2
            ) + 14
        }
        if let topTrack = data.topTracks.first {
            highlightY = canvas.caption(captions[1], of: captions, at: highlightY, x: highlightX, width: highlightWidth) + 3
            highlightY = canvas.text(
                topTrack.name, font: .systemFont(ofSize: 16, weight: .heavy), color: .white,
                at: highlightY, x: highlightX, maxWidth: highlightWidth, lines: 2
            ) + 2
            highlightY = canvas.text(topTrack.artistName, style: .subtitle(12), at: highlightY, x: highlightX, maxWidth: highlightWidth)
        }
        cursor = max(cursor + collageSide + 22, highlightY + 14)

        cursor = canvas.statTable([
            (String(localized: "MINUTES LISTENED"), RecapFormat.count(data.totalMinutes)),
            (String(localized: "TRACKS PLAYED"), RecapFormat.count(data.totalPlays)),
            (String(localized: "ARTISTS"), RecapFormat.count(data.distinctArtists)),
        ], at: cursor) + 20
        canvas.drawPersonaPill(data.persona, x: margin, topY: cursor)
    }

    private static func drawRanked(
        _ canvas: StoryCanvas, caption: String,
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
        blockY = canvas.display("#\(1.formatted())", size: 22, color: canvas.theme.accent, at: blockY, x: blockX) + 2
        blockY = canvas.text(
            first.title, font: .systemFont(ofSize: 24, weight: .heavy), color: .white,
            at: blockY, x: blockX, maxWidth: blockWidth, lines: 3
        ) + 3
        if let subtitle = first.subtitle {
            blockY = canvas.text(subtitle, style: .subtitle(14), at: blockY, x: blockX, maxWidth: blockWidth) + 2
        }
        canvas.line(
            String(localized: "\(RecapFormat.count(first.plays)) plays"), size: 13, weight: .bold,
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
            cursor = canvas.line(String(localized: "\(percent) of all my plays"), size: 14, weight: .bold, color: .white, at: cursor) + 3
        }
        canvas.text(footnote, style: .subtitle(13), at: cursor)
    }

    private static func drawNumbers(_ canvas: StoryCanvas, data: YearInMusicData, cursor: inout CGFloat) {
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

    private static func drawPoster(_ canvas: StoryCanvas, data: YearInMusicData, artwork: StoryArtwork, compact: Bool, cursor: inout CGFloat) {
        if !compact {
            cursor = canvas.text(String(localized: "MY YEAR IN MUSIC"), style: .caption, at: cursor) + 2
        }
        cursor = canvas.display(yearText(data.year), size: compact ? 40 : 52, color: .white, at: cursor) + (compact ? 10 : 14)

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
        let columns = [margin, margin + columnWidth + 18]
        let listTop = canvas.captions(
            [String(localized: "TOP ARTISTS"), String(localized: "TOP TRACKS")], at: cursor, x: columns, width: columnWidth
        )
        let leftBottom = canvas.miniList(
            data.topArtists.map { ($0.name, $0.playCount) }, x: columns[0], topY: listTop, width: columnWidth, compact: compact
        )
        let rightBottom = canvas.miniList(
            data.topTracks.map { ($0.name, $0.playCount) }, x: columns[1], topY: listTop, width: columnWidth, compact: compact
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

    /// The year in the digits the card's other numbers wear, which in Arabic are not the Latin ones.
    private static func yearText(_ year: Int) -> String {
        year.formatted(.number.grouping(.never))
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
}
