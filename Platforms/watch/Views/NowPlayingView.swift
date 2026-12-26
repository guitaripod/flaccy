import FlaccyCore
import SwiftUI
import WatchKit

struct NowPlayingView: View {

    var body: some View {
        NowPlayingScreen().screenshotEnvironment()
    }
}

private struct NowPlayingScreen: View {

    @Environment(WatchAudioPlayer.self) private var player
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    @State private var look: CoverLook?
    @State private var isShowingQueue = NowPlayingScreen.opensQueueForScreenshots
    @State private var isVolumeVisible = false
    @State private var volumeChangeCount = 0

    /// Simulator-only screenshot hook: `--shot-queue` opens the Up Next sheet
    /// at once, since the simulator cannot be tapped from the command line.
    private static var opensQueueForScreenshots: Bool {
        #if targetEnvironment(simulator)
        ProcessInfo.processInfo.arguments.contains("--shot-queue")
        #else
        false
        #endif
    }

    private static let volumeHUDDuration: Duration = .milliseconds(1500)

    var body: some View {
        @Bindable var player = player

        Group {
            if let item = player.currentItem {
                nowPlaying(item)
                    .focusable()
                    .digitalCrownRotation(
                        $player.volume,
                        from: 0, through: 1, by: 0.02,
                        sensitivity: .low,
                        isContinuous: false,
                        isHapticFeedbackEnabled: true
                    )
                    .overlay(alignment: .top) { volumeOverlay }
                    .onChange(of: player.volume) { volumeDidChange() }
                    .task(id: isVolumeVisible ? volumeChangeCount : -1) { await hideVolumeAfterPause() }
                    .sheet(isPresented: $isShowingQueue) { QueueView() }
                    .toolbar { modes }
            } else {
                notPlaying
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .containerBackground(for: .navigation) { background }
        .task(id: player.currentItem?.id) { await refreshLook() }
    }

    /// Shuffle, the queue and repeat stand in the corners at the foot of the glass, which the system rounds them into.
    @ToolbarContentBuilder private var modes: some ToolbarContent {
        if !isLuminanceReduced {
            ToolbarItemGroup(placement: .bottomBar) {
                ShuffleModeButton()
                QueueButton { isShowingQueue = true }
                RepeatModeButton()
            }
        }
    }

    private func nowPlaying(_ item: MediaItem) -> some View {
        ViewThatFits(in: .vertical) {
            ForEach(NowPlayingMetrics.roomiestFirst, id: \.self) { metrics in
                layout(item, metrics: metrics)
            }
            ScrollView { layout(item, metrics: .smallest) }
        }
        .padding(.horizontal, WatchScreen.edge)
    }

    private func layout(_ item: MediaItem, metrics: NowPlayingMetrics) -> some View {
        VStack(spacing: metrics.spacing) {
            Spacer(minLength: 0)
            SongTitle(title: item.title, artist: item.artist, metrics: metrics)
            PlaybackScrubber(metrics: metrics)
            TransportRow(metrics: metrics)
        }
        .padding(.bottom, NowPlayingMetrics.barGap)
    }

    private var volumeOverlay: some View {
        VolumeHUD(volume: player.volume)
            .opacity(isVolumeVisible && !isLuminanceReduced ? 1 : 0)
            .animation(.easeOut(duration: 0.2), value: isVolumeVisible)
            .allowsHitTesting(false)
    }

    private func volumeDidChange() {
        isVolumeVisible = true
        volumeChangeCount &+= 1
    }

    /// The pill stays only while the crown keeps moving: each turn restarts
    /// this wait, and the fade begins once the crown has been still.
    private func hideVolumeAfterPause() async {
        guard isVolumeVisible, !LibraryShots.holdsVolume else { return }
        try? await Task.sleep(for: Self.volumeHUDDuration)
        guard !Task.isCancelled else { return }
        isVolumeVisible = false
    }

    private func refreshLook() async {
        guard let item = player.currentItem else {
            look = nil
            return
        }
        let found = await CoverLooks.shared.look(of: item)
        withAnimation(.easeInOut(duration: 0.6)) { look = found }
    }

    @ViewBuilder
    private var background: some View {
        if let item = player.currentItem {
            ArtworkBackdrop(data: item.artworkData, seed: item.albumTitle + item.artist, look: look)
        } else {
            Color.black
        }
    }

    private var notPlaying: some View {
        ScrollView {
            VStack(spacing: 8) {
                Image(systemName: "music.note")
                    .font(.system(size: 26))
                    .foregroundStyle(WatchTheme.accentGradient)
                Text("Nothing Playing")
                    .font(.headline)
                Text("Pick an album to start.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }
}

/// The song over its artist, drifting when it is longer than the glass is wide.
struct SongTitle: View {

    @Environment(\.isLuminanceReduced) private var isDimmed

    let title: String
    let artist: String
    let metrics: NowPlayingMetrics

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MarqueeText(text: title, font: metrics.titleFont, isAnimated: !isDimmed)
            MarqueeText(text: artist, font: metrics.artistFont, isAnimated: !isDimmed)
                .foregroundStyle(.white.opacity(isDimmed ? 0.6 : 0.78))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The scrubber of the music on this watch. It alone follows the playhead, so nothing else on the screen is drawn again
/// four times a second.
private struct PlaybackScrubber: View {

    @Environment(WatchAudioPlayer.self) private var player
    @Environment(\.isLuminanceReduced) private var isDimmed

    let metrics: NowPlayingMetrics

    @State private var scrubFraction: Double?

    var body: some View {
        VStack(spacing: 0) {
            NowPlayingProgressBar(
                progress: player.progress,
                duration: player.duration,
                isDimmed: isDimmed,
                height: metrics.progressHeight,
                scrubFraction: $scrubFraction,
                onSeek: seek
            )
            if metrics.showsTimes {
                PlaybackTimes(shown: scrubFraction.map { $0 * player.duration } ?? player.currentTime, duration: player.duration)
            }
        }
        .playbackOrder()
    }

    private func seek(to fraction: Double) {
        player.seek(to: fraction * player.duration)
        WKInterfaceDevice.current().play(.click)
    }
}

/// How far the song is and how much of it is left.
struct PlaybackTimes: View {

    @Environment(\.isLuminanceReduced) private var isDimmed

    let shown: TimeInterval
    let duration: TimeInterval

    var body: some View {
        HStack {
            Text(TimeFormat.string(shown))
            Spacer()
            Text("-" + TimeFormat.string(max(0, duration - shown)))
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.white.opacity(0.7))
        .opacity(isDimmed ? 0 : 1)
        .accessibilityHidden(true)
    }
}
