import FlaccyCore
import SwiftUI

/// The head of an album's or a playlist's page: its cover beside who made it and how much of it there is, then Play and
/// Shuffle, all of it in sight on the smallest case before anything is scrolled. The name is the page's title.
struct CollectionHeader: View {

    @Environment(\.dynamicTypeSize) private var typeSize

    let artwork: Data?
    let seed: String
    let title: String
    let items: [MediaItem]
    let onPlay: () -> Void
    let onShuffle: () -> Void

    private static let buttonHeight: CGFloat = 44

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                if !typeSize.isAccessibilitySize {
                    ArtworkView(data: artwork, seed: seed, cornerRadius: 12, side: WatchScreen.headCover)
                        .accessibilityHidden(true)
                }
                facts
            }
            HStack(spacing: 6) {
                playButton
                shuffleButton
            }
        }
        .buttonStyle(PressScaleButtonStyle())
        .disabled(items.isEmpty)
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: title)
                .font(.headline)
                .lineLimit(typeSize.isAccessibilitySize ? 4 : 3)
            Text(verbatim: WatchFormat.songs(items.count))
            Text(verbatim: WatchFormat.shortRuntime(items.reduce(0) { $0 + $1.duration }))
        }
        .font(.caption2)
        .foregroundStyle(.white.opacity(0.75))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var playButton: some View {
        Button(action: onPlay) {
            CapsuleLabel(title: Text("Play"), symbol: "play.fill", height: Self.buttonHeight)
                .foregroundStyle(.black.opacity(0.85))
                .background(WatchTheme.accentGradient, in: Capsule())
        }
    }

    private var shuffleButton: some View {
        Button(action: onShuffle) {
            Image(systemName: "shuffle")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: Self.buttonHeight * 1.2, height: Self.buttonHeight)
                .background(.white.opacity(0.18), in: Capsule())
        }
        .accessibilityLabel(Text("Shuffle"))
    }
}

/// Play Next and Add to Queue for a whole album or playlist, spelled out at the foot of its page.
struct QueueCollectionButtons: View {

    @Environment(WatchAudioPlayer.self) private var player

    let items: [MediaItem]

    var body: some View {
        Button { player.playNext(items) } label: { Label("Play Next", systemImage: "text.insert") }
            .id("queueing")
        Button { player.enqueue(items) } label: { Label("Add to Queue", systemImage: "text.append") }
    }
}

extension View {

    /// Play Next and Add to Queue behind a swipe on a song's row, and as actions for VoiceOver.
    func queueSwipeActions(for item: MediaItem, player: WatchAudioPlayer) -> some View {
        swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button { player.playNext([item]) } label: { Label("Play Next", systemImage: "text.insert") }
            Button { player.enqueue([item]) } label: { Label("Add to Queue", systemImage: "text.append") }
        }
    }
}
