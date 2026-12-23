#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The Recap's share cards, drawn straight into a bitmap with the Year in Music canvas on iPhone, iPad and Mac, so a
/// chart card wears the same grain, washes and type as the year's cards. The canvas is 360 points wide (360×640 for
/// a story, 360×450 for a feed post) and renders at 3×, 1080 pixels across. Each list fits as many rows as its format
/// has room for, so a story shows more of the chart than a post.
nonisolated enum ChartCardRenderer {

    private static let margin = StoryCardRenderer.margin
    private static let rowStep: CGFloat = 44

    static func makeImage(
        kind: ChartShareKind, data: RecapData, artwork: ChartShareArtwork,
        theme: StoryTheme, format: StoryFormat = .story, scale: CGFloat = 3
    ) -> PlatformImage? {
        StoryCanvas.image(size: format.canvasSize, scale: scale, theme: theme) { canvas in
            draw(kind: kind, data: data, artwork: artwork, format: format, on: canvas)
        }
    }

    private static func draw(kind: ChartShareKind, data: RecapData, artwork: ChartShareArtwork, format: StoryFormat, on canvas: StoryCanvas) {
        canvas.drawBackground(backdrop: artwork.backdrop)
        canvas.drawWatermark(data.period.shortName.localizedUppercase, fontSize: format == .post ? 104 : 150)
        let story = format == .story
        canvas.drawChrome(
            corner: story ? String(localized: "RECAP") : data.period.shareTitle.localizedUppercase,
            footer: story ? data.period.shareSpan().localizedUppercase : String(localized: "RECAP")
        )

        var cursor: CGFloat = story ? 74 : 62
        let bottom = canvas.size.height - 78
        switch kind {
        case .artists:
            drawList(
                canvas, caption: String(localized: "MY TOP ARTISTS"), period: story ? data.period : nil,
                entries: data.topArtists.map { ($0.name, nil, $0.playCount) },
                art: artwork.artists, totalPlays: data.totalPlays, bottom: bottom, cursor: &cursor
            )
        case .albums:
            drawList(
                canvas, caption: String(localized: "MY TOP ALBUMS"), period: story ? data.period : nil,
                entries: data.topAlbums.map { ($0.name, $0.artistName, $0.playCount) },
                art: artwork.albums, totalPlays: data.totalPlays, bottom: bottom, cursor: &cursor
            )
        case .tracks:
            drawList(
                canvas, caption: String(localized: "MY TOP TRACKS"), period: story ? data.period : nil,
                entries: data.topTracks.map { ($0.name, $0.artistName, $0.playCount) },
                art: artwork.tracks, totalPlays: data.totalPlays, bottom: bottom, cursor: &cursor
            )
        case .collage:
            drawCollage(canvas, data: data, artwork: artwork, story: story, bottom: bottom, cursor: &cursor)
        case .overview:
            drawOverview(canvas, data: data, artwork: artwork, story: story, cursor: &cursor)
        }
    }

    /// The period in the display face under the caption, on the cards tall enough to carry it.
    private static func drawPeriodTitle(_ canvas: StoryCanvas, period: ChartPeriod?, cursor: inout CGFloat) {
        guard let period else { return }
        cursor = canvas.display(period.shareTitle, size: 38, color: .white, at: cursor) + 16
    }

    private static func drawList(
        _ canvas: StoryCanvas, caption: String, period: ChartPeriod?,
        entries: [(title: String, subtitle: String?, plays: Int)],
        art: [PlatformImage?], totalPlays: Int, bottom: CGFloat, cursor: inout CGFloat
    ) {
        cursor = canvas.text(caption, style: .caption, at: cursor) + (period == nil ? 16 : 4)
        drawPeriodTitle(canvas, period: period, cursor: &cursor)
        guard let first = entries.first else { return }

        let heroSide: CGFloat = period == nil ? 96 : 116
        canvas.drawTile(
            image: art.first ?? nil, name: first.title,
            rect: CGRect(x: margin, y: cursor, width: heroSide, height: heroSide),
            cornerRadius: 18, monogramFontSize: heroSide * 0.42, glows: true
        )
        var blockY = cursor + 2
        let blockX = margin + heroSide + 16
        let blockWidth = canvas.size.width - blockX - margin
        blockY = canvas.display("#\(1.formatted())", size: 20, color: canvas.theme.accent, at: blockY, x: blockX) + 2
        blockY = canvas.text(
            first.title, font: .systemFont(ofSize: period == nil ? 20 : 23, weight: .heavy), color: .white,
            at: blockY, x: blockX, maxWidth: blockWidth, lines: first.subtitle == nil ? 3 : 2
        ) + 3
        if let subtitle = first.subtitle {
            blockY = canvas.text(subtitle, style: .subtitle(14), at: blockY, x: blockX, maxWidth: blockWidth) + 2
        }
        canvas.line(
            oneOf: playsWordings(first.plays, of: totalPlays), size: 13, weight: .bold, color: canvas.theme.accent,
            at: blockY + 4, x: blockX, maxWidth: blockWidth, smallest: 10
        )
        cursor += heroSide + 14

        let room = max(0, Int((bottom - cursor) / rowStep))
        for (offset, entry) in entries.dropFirst().prefix(room).enumerated() {
            canvas.hairline(at: cursor)
            cursor += 5
            let position = offset + 1
            let share = first.plays > 0 ? CGFloat(entry.plays) / CGFloat(first.plays) : 0
            cursor = canvas.rankedRow(
                rank: position + 1, entry: entry, art: art.indices.contains(position) ? art[position] : nil,
                share: share, topY: cursor
            ) + 5
        }
        canvas.closingHairline(at: cursor)
    }

    /// The period's top albums as a three-by-three wall of covers, the leaders named under it when the card is tall.
    private static func drawCollage(
        _ canvas: StoryCanvas, data: RecapData, artwork: ChartShareArtwork, story: Bool, bottom: CGFloat, cursor: inout CGFloat
    ) {
        cursor = canvas.text(String(localized: "MY TOP ALBUMS"), style: .caption, at: cursor) + (story ? 4 : 14)
        drawPeriodTitle(canvas, period: story ? data.period : nil, cursor: &cursor)

        let albums = Array(data.topAlbums.prefix(9))
        let columns = albums.count >= 9 ? 3 : (albums.count >= 4 ? 2 : 1)
        let shown = Array(albums.prefix(columns * columns))
        let available = canvas.size.width - margin * 2
        let side = min(available, bottom - cursor - (story ? 120 : 4))
        let gap: CGFloat = columns == 1 ? 0 : 5
        let tile = (side - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let originX = margin + (available - side) / 2
        for (index, album) in shown.enumerated() {
            let rect = CGRect(
                x: originX + CGFloat(index % columns) * (tile + gap),
                y: cursor + CGFloat(index / columns) * (tile + gap),
                width: tile, height: tile
            )
            canvas.drawTile(
                image: artwork.albums.indices.contains(index) ? artwork.albums[index] : nil, name: album.name,
                rect: rect, cornerRadius: columns == 1 ? 18 : 10, monogramFontSize: tile * 0.4, glows: index == 0
            )
        }
        cursor += side + 16

        guard story else { return }
        for (index, album) in shown.prefix(3).enumerated() {
            canvas.text((index + 1).formatted(), font: .systemFont(ofSize: 13, weight: .heavy), color: canvas.theme.accent, at: cursor, x: margin)
            let titleBottom = canvas.text(
                album.name, font: .systemFont(ofSize: 15, weight: .bold), color: .white,
                at: cursor - 1, x: margin + 20, maxWidth: available - 20
            )
            cursor = canvas.text(album.artistName, style: .subtitle(12), at: titleBottom, x: margin + 20, maxWidth: available - 20) + 6
        }
    }

    /// The period at a glance: the top albums, the leading artist and track, the totals and the listener's persona.
    private static func drawOverview(_ canvas: StoryCanvas, data: RecapData, artwork: ChartShareArtwork, story: Bool, cursor: inout CGFloat) {
        cursor = canvas.text(String(localized: "MY RECAP"), style: .caption, at: cursor) + (story ? 4 : 14)
        drawPeriodTitle(canvas, period: story ? data.period : nil, cursor: &cursor)

        let collageSide: CGFloat = story ? 148 : 128
        canvas.drawCollage(artwork: artwork.storyArtwork, albums: Array(data.topAlbums.prefix(4)), side: collageSide, x: margin, y: cursor)
        var highlightY = cursor + 4
        let highlightX = margin + collageSide + 18
        let highlightWidth = canvas.size.width - highlightX - margin
        let captions = [String(localized: "TOP ARTIST"), String(localized: "TOP TRACK")]
        if let topArtist = data.topArtists.first {
            highlightY = canvas.caption(captions[0], of: captions, at: highlightY, x: highlightX, width: highlightWidth) + 3
            highlightY = canvas.text(
                topArtist.name, font: .systemFont(ofSize: 20, weight: .heavy), color: .white,
                at: highlightY, x: highlightX, maxWidth: highlightWidth, lines: 2
            ) + 12
        }
        if let topTrack = data.topTracks.first {
            highlightY = canvas.caption(captions[1], of: captions, at: highlightY, x: highlightX, width: highlightWidth) + 3
            highlightY = canvas.text(
                topTrack.name, font: .systemFont(ofSize: 15, weight: .heavy), color: .white,
                at: highlightY, x: highlightX, maxWidth: highlightWidth, lines: 2
            ) + 2
            highlightY = canvas.text(topTrack.artistName, style: .subtitle(12), at: highlightY, x: highlightX, maxWidth: highlightWidth)
        }
        cursor = max(cursor + collageSide + 20, highlightY + 12)

        var rows = [
            (String(localized: "MINUTES LISTENED"), RecapFormat.count(data.totalMinutes)),
            (String(localized: "TRACKS PLAYED"), RecapFormat.count(data.totalPlays)),
        ]
        if data.streak > 1 {
            rows.append((String(localized: "DAY STREAK"), RecapFormat.count(data.streak)))
        }
        cursor = canvas.statTable(rows, at: cursor) + 20
        if story, data.hasScrobbles {
            canvas.drawPersonaPill(data.persona, x: margin, topY: cursor)
        }
    }

    /// The leader's plays, with their share of the period's plays unless that is all of them or rounds below one percent:
    /// spelled out, and as the bare percentage for a language whose words are too long for the room beside the cover.
    private static func playsWordings(_ plays: Int, of total: Int) -> [String] {
        let count = String(localized: "\(RecapFormat.count(plays)) plays")
        let share = total > plays ? Double(plays) / Double(total) : 0
        guard share >= 0.005 else { return [count] }
        let percent = share.formatted(.percent.precision(.fractionLength(0)))
        return [count + " · " + String(localized: "\(percent) of plays"), count + " · " + percent]
    }
}
