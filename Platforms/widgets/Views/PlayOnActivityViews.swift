#if os(iOS) && (WIDGET_EXTENSION || DEBUG)
import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

#if WIDGET_EXTENSION
struct PlayOnActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PlayOnActivityAttributes.self) { context in
            PlayOnActivityCard(state: context.state, isStale: context.isStale)
                .padding(16)
                .activityBackgroundTint(Color(red: 0.09, green: 0.09, blue: 0.11).opacity(0.82))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(WidgetRoute.nowPlaying.url)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    PlayOnActivityCard(state: context.state, isStale: context.isStale)
                        .padding(.horizontal, 6)
                        .padding(.bottom, 6)
                }
            } compactLeading: {
                WidgetArtworkView(file: context.isStale ? nil : context.state.artworkFile, glyph: "music.note", cornerRadius: 5)
                    .frame(width: 24, height: 24)
            } compactTrailing: {
                Image(systemName: context.state.symbol)
                    .foregroundStyle(.orange)
            } minimal: {
                Image(systemName: context.state.symbol)
                    .foregroundStyle(.orange)
            }
            .widgetURL(WidgetRoute.nowPlaying.url)
            .keylineTint(.orange)
        }
    }
}
#endif

/// The song on the other device, where it plays, and the buttons that work it, with Play Here at the end. Once the song this
/// iPhone last heard of must be over, the card names only the device, since Flaccy sleeps behind the lock screen and cannot
/// know the next one; its buttons go on working.
struct PlayOnActivityCard: View {

    let state: PlayOnActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                WidgetArtworkView(file: isStale ? nil : state.artworkFile, glyph: "music.note", cornerRadius: 10)
                    .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Label(line, systemImage: state.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text(isStale ? state.device : state.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                    if !isStale, !state.artist.isEmpty {
                        Text(state.artist)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 0) {
                PlayerButton(action: PreviousSongIntent(), systemImage: "backward.fill", label: "Previous Song", size: 36)
                Spacer(minLength: 0)
                PlayPauseButton(isPlaying: state.isPlaying, size: 40)
                Spacer(minLength: 0)
                PlayerButton(action: NextSongIntent(), systemImage: "forward.fill", label: "Next Song", size: 36)
                Spacer(minLength: 0)
                Button(intent: PlayHereControlIntent()) {
                    Text("Play Here")
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(.white.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var line: String {
        if isStale { return String(localized: "Flaccy") }
        return state.isPlaying ? String(localized: "Playing on \(state.device)") : String(localized: "Paused")
    }
}
#endif
