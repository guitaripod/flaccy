#if WIDGET_EXTENSION || DEBUG
import SwiftUI
import WidgetKit

/// Jump Back In as a widget: the albums, playlists, mixes and radios Home offers, each one a link straight back to
/// it. A row of four in the medium size and a grid of six, the six Home shows, in the large one.
struct RecentsWidgetView: View {

    let shelf: WidgetShelf
    let family: WidgetFamily

    private struct Layout {
        let columns: Int
        let rows: Int
        let showsSubtitle: Bool
    }

    private var layout: Layout {
        switch family {
        case .systemMedium: Layout(columns: 4, rows: 1, showsSubtitle: true)
        default: Layout(columns: 3, rows: 2, showsSubtitle: true)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemMedium ? 8 : 12) {
            header
            if shelf.recents.isEmpty {
                empty
            } else {
                grid
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("Jump Back In")
                .font(.system(size: family == .systemMedium ? 13 : 15, weight: .bold))
                .foregroundStyle(.white)
                .widgetAccentable()
            Spacer(minLength: 0)
            Image(systemName: "music.note")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white.opacity(0.55))
        }
        .lineLimit(1)
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.stack")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
            Text("Albums, playlists and mixes you play show up here.")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var grid: some View {
        GeometryReader { proxy in
            let layout = layout
            let spacingX: CGFloat = family == .systemMedium ? 10 : 12
            let spacingY: CGFloat = 10
            let labelHeight: CGFloat = layout.showsSubtitle ? 33 : 17
            let byWidth = (proxy.size.width - spacingX * CGFloat(layout.columns - 1)) / CGFloat(layout.columns)
            let byHeight = (proxy.size.height - spacingY * CGFloat(layout.rows - 1)) / CGFloat(layout.rows) - labelHeight
            let side = max(0, min(byWidth, byHeight))
            let shown = Array(shelf.recents.prefix(layout.columns * layout.rows))
            let gapX = layout.columns > 1
                ? (proxy.size.width - side * CGFloat(layout.columns)) / CGFloat(layout.columns - 1)
                : 0
            let gapY = layout.rows > 1
                ? min(18, max(spacingY, (proxy.size.height - (side + labelHeight) * CGFloat(layout.rows)) / CGFloat(layout.rows - 1)))
                : 0
            VStack(alignment: .leading, spacing: gapY) {
                ForEach(0..<layout.rows, id: \.self) { row in
                    HStack(alignment: .top, spacing: gapX) {
                        ForEach(0..<layout.columns, id: \.self) { column in
                            let index = row * layout.columns + column
                            if index < shown.count {
                                tile(shown[index], side: side, showsSubtitle: layout.showsSubtitle)
                            } else {
                                Color.clear.frame(width: side, height: side + labelHeight)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func tile(_ recent: WidgetShelf.Recent, side: CGFloat, showsSubtitle: Bool) -> some View {
        Link(destination: recent.link) {
            VStack(alignment: .leading, spacing: 3) {
                WidgetArtworkView(file: recent.artworkFile, glyph: recent.glyph, cornerRadius: max(6, side * 0.1))
                    .frame(width: side, height: side)
                VStack(alignment: .leading, spacing: 0) {
                    Text(recent.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                    if showsSubtitle {
                        Text(recent.subtitle.isEmpty ? Self.kindName(recent.kind) : recent.subtitle)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }
                .lineLimit(1)
                .frame(width: side, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// What stands under an entry whose context names no artist: what kind of thing it is.
    private static func kindName(_ kind: String) -> String {
        switch kind {
        case "playlist": String(localized: "Playlist")
        case "mix": String(localized: "Mix")
        case "radio": String(localized: "Radio")
        default: String(localized: "Album")
        }
    }
}
#endif
