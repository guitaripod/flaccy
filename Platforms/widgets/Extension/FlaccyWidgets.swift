import AppIntents
import SwiftUI
import WidgetKit

@main
struct FlaccyWidgetsBundle: WidgetBundle {
    var body: some Widget {
        NowPlayingWidget()
        RecentsWidget()
        PlayPauseControl()
        NextSongControl()
        LibraryRadioControl()
        PlayHereControl()
        #if os(iOS)
        PlayOnActivityWidget()
        #endif
    }
}

struct ShelfEntry: TimelineEntry {
    let date: Date
    let shelf: WidgetShelf
}

/// Reads the shelf the app wrote. The app asks for a redraw whenever it changes, so a timeline is one entry that
/// never expires on its own.
struct ShelfProvider: TimelineProvider {

    func placeholder(in context: Context) -> ShelfEntry {
        ShelfEntry(date: .now, shelf: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (ShelfEntry) -> Void) {
        completion(ShelfEntry(date: .now, shelf: WidgetShelfStore.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ShelfEntry>) -> Void) {
        completion(Timeline(entries: [ShelfEntry(date: .now, shelf: WidgetShelfStore.read())], policy: .never))
    }
}

struct NowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.nowPlaying, provider: ShelfProvider()) { entry in
            NowPlayingEntryView(shelf: entry.shelf)
        }
        .configurationDisplayName("Now Playing")
        .description("See what Flaccy is playing, and play, pause or skip without opening it.")
        .supportedFamilies(Self.families)
    }

    private static var families: [WidgetFamily] {
        #if os(iOS)
        [.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline]
        #else
        [.systemSmall, .systemMedium]
        #endif
    }
}

struct NowPlayingEntryView: View {
    @Environment(\.widgetFamily) private var family
    let shelf: WidgetShelf

    var body: some View {
        NowPlayingWidgetView(shelf: shelf, family: family)
            .containerBackground(for: .widget) {
                if family.isAccessory {
                    Color.clear
                } else {
                    WidgetBackdrop(tint: shelf.nowPlaying?.tint)
                }
            }
    }
}

struct RecentsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.recents, provider: ShelfProvider()) { entry in
            RecentsEntryView(shelf: entry.shelf)
        }
        .configurationDisplayName("Jump Back In")
        .description("Go straight back to the albums, playlists and mixes you played.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct RecentsEntryView: View {
    @Environment(\.widgetFamily) private var family
    let shelf: WidgetShelf

    var body: some View {
        RecentsWidgetView(shelf: shelf, family: family)
            .containerBackground(for: .widget) {
                WidgetBackdrop(tint: shelf.nowPlaying?.tint)
            }
    }
}

extension WidgetFamily {
    var isAccessory: Bool {
        switch self {
        case .accessoryCircular, .accessoryRectangular, .accessoryInline: true
        default: false
        }
    }
}

extension WidgetShelf {

    /// What the widget gallery redacts while the real shelf loads.
    static let placeholder = WidgetShelf(
        nowPlaying: NowPlaying(title: "Flaccy", artist: "Flaccy", album: "Flaccy", artworkFile: nil, tint: nil),
        isPlaying: false,
        recents: (0..<6).map {
            Recent(key: "placeholder:\($0)", kind: "album", contextID: "", title: "Flaccy", subtitle: "Flaccy", artworkFile: nil, glyph: "square.stack")
        }
    )
}
