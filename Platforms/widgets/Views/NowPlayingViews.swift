#if WIDGET_EXTENSION || DEBUG
import AppIntents
import SwiftUI
import WidgetKit

/// The Now Playing widget in every size it comes in: the cover, the song and its artist, and the player's own
/// buttons, which run in the app without opening it. Before anything has played it offers only Play, which picks the
/// saved queue back up.
struct NowPlayingWidgetView: View {

    let shelf: WidgetShelf
    let family: WidgetFamily

    var body: some View {
        switch family {
        case .accessoryCircular:
            NowPlayingCircular(isPlaying: shelf.isPlaying)
        case .accessoryRectangular:
            NowPlayingRectangular(shelf: shelf)
        case .accessoryInline:
            NowPlayingInline(shelf: shelf)
        case .systemMedium:
            NowPlayingMedium(shelf: shelf)
        default:
            NowPlayingSmall(shelf: shelf)
        }
    }
}

/// The words the widget shows for the song, with the empty-shelf wording in one place.
struct NowPlayingText {

    let shelf: WidgetShelf

    var title: String {
        shelf.nowPlaying?.title ?? String(localized: "Nothing Playing")
    }

    var subtitle: String {
        guard let song = shelf.nowPlaying else { return String(localized: "Tap play to pick up where you left off.") }
        return song.artist.isEmpty ? song.album : song.artist
    }

    var status: String {
        guard let song = shelf.nowPlaying else { return String(localized: "Flaccy") }
        if shelf.isPlaying, let device = song.device { return String(localized: "Playing on \(device)") }
        return shelf.isPlaying ? String(localized: "Now Playing") : String(localized: "Paused")
    }
}

/// One of the player's buttons, sized for where it sits.
struct PlayerButton<Action: AppIntent>: View {

    let action: Action
    let systemImage: String
    let label: LocalizedStringKey
    var size: CGFloat = 32
    var filled = false

    var body: some View {
        Button(intent: action) {
            ZStack {
                if filled {
                    Circle().fill(.white)
                }
                Image(systemName: systemImage)
                    .font(.system(size: size * (filled ? 0.42 : 0.56), weight: .bold))
                    .foregroundStyle(filled ? Color.black.opacity(0.85) : .white)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
        .widgetAccentable()
    }
}

struct PlayPauseButton: View {

    let isPlaying: Bool
    var size: CGFloat = 32
    var filled = true

    var body: some View {
        PlayerButton(
            action: TogglePlaybackIntent(), systemImage: isPlaying ? "pause.fill" : "play.fill",
            label: isPlaying ? "Pause" : "Play", size: size, filled: filled
        )
    }
}

struct NowPlayingSmall: View {

    let shelf: WidgetShelf

    var body: some View {
        let text = NowPlayingText(shelf: shelf)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                WidgetArtworkView(file: shelf.nowPlaying?.artworkFile, glyph: "music.note", cornerRadius: 12)
                    .frame(width: 66, height: 66)
                    .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
                Spacer(minLength: 6)
                VStack(spacing: 8) {
                    PlayPauseButton(isPlaying: shelf.isPlaying, size: 32)
                    if shelf.nowPlaying != nil {
                        PlayerButton(action: NextSongIntent(), systemImage: "forward.fill", label: "Next Song", size: 26)
                    }
                }
            }
            Spacer(minLength: 8)
            Text(text.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
            Text(text.subtitle)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(shelf.nowPlaying == nil ? 2 : 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(WidgetRoute.nowPlaying.url)
    }
}

struct NowPlayingMedium: View {

    let shelf: WidgetShelf

    var body: some View {
        let text = NowPlayingText(shelf: shelf)
        HStack(spacing: 14) {
            WidgetArtworkView(file: shelf.nowPlaying?.artworkFile, glyph: "music.note", cornerRadius: 14)
                .aspectRatio(1, contentMode: .fit)
                .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
            VStack(alignment: .leading, spacing: 0) {
                Text(text.status)
                    .font(.system(size: 11, weight: .bold))
                    .textCase(.uppercase)
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                Spacer(minLength: 3)
                Text(text.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                Text(text.subtitle)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(shelf.nowPlaying == nil ? 2 : 1)
                Spacer(minLength: 8)
                if shelf.nowPlaying == nil {
                    PlayPauseButton(isPlaying: false, size: 42)
                } else {
                    HStack(spacing: 0) {
                        PlayerButton(action: PreviousSongIntent(), systemImage: "backward.fill", label: "Previous Song", size: 34)
                        Spacer(minLength: 0)
                        PlayPauseButton(isPlaying: shelf.isPlaying, size: 42)
                        Spacer(minLength: 0)
                        PlayerButton(action: NextSongIntent(), systemImage: "forward.fill", label: "Next Song", size: 34)
                    }
                    .frame(maxWidth: 170)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .widgetURL(WidgetRoute.nowPlaying.url)
    }
}

struct NowPlayingCircular: View {

    let isPlaying: Bool

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            PlayPauseButton(isPlaying: isPlaying, size: 40, filled: false)
        }
    }
}

struct NowPlayingRectangular: View {

    let shelf: WidgetShelf

    var body: some View {
        let text = NowPlayingText(shelf: shelf)
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Label(text.status, systemImage: "music.note")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .widgetAccentable()
                Text(text.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(text.subtitle)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PlayPauseButton(isPlaying: shelf.isPlaying, size: 30, filled: false)
        }
        .widgetURL(WidgetRoute.nowPlaying.url)
    }
}

struct NowPlayingInline: View {

    let shelf: WidgetShelf

    var body: some View {
        let text = NowPlayingText(shelf: shelf)
        let line = shelf.nowPlaying.map { $0.artist.isEmpty ? $0.title : "\($0.title) · \($0.artist)" } ?? text.title
        Label(line, systemImage: shelf.isPlaying ? "play.fill" : "pause.fill")
            .widgetURL(WidgetRoute.nowPlaying.url)
    }
}
#endif
