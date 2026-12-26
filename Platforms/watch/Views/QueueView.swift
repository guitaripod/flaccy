import FlaccyCore
import SwiftUI
import WatchKit

/// The Up Next sheet: the playing track on top, then everything queued after
/// it. Tap a row to jump there, swipe to remove it.
struct QueueView: View {

    @Environment(WatchAudioPlayer.self) private var player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let item = player.currentItem {
                    Section("Now Playing") {
                        NowPlayingRow(item: item, isPlaying: player.isPlaying)
                    }
                }
                Section("Up Next") {
                    if player.upNext.isEmpty {
                        emptyState
                    } else {
                        ForEach(Array(player.upNext.enumerated()), id: \.offset) { offset, item in
                            upNextRow(item, absoluteIndex: player.currentIndex + 1 + offset)
                                .id(rowIdentity(at: offset))
                        }
                        clearButton
                    }
                }
            }
            .navigationTitle("Queue")
            .navigationBarTitleDisplayMode(.inline)
            .screenshotScroll()
        }
    }

    /// The first queued song answers to the `upnext` landmark of
    /// `--shot-scroll`; every other row is identified by its position.
    private func rowIdentity(at offset: Int) -> String {
        offset == 0 ? "upnext" : "next-\(offset)"
    }

    private func upNextRow(_ item: MediaItem, absoluteIndex: Int) -> some View {
        Button {
            WKInterfaceDevice.current().play(.click)
            player.jumpTo(index: absoluteIndex)
            dismiss()
        } label: {
            QueueRowLabel(item: item)
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                player.removeFromQueue(at: absoluteIndex)
            } label: {
                Label("Remove", systemImage: "trash")
            }
        }
        .accessibilityHint("Plays this track now")
    }

    private var clearButton: some View {
        Button(role: .destructive) {
            player.clearUpNext()
        } label: {
            Label("Clear Up Next", systemImage: "xmark.circle")
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .id("end")
    }

    private var emptyState: some View {
        VStack(spacing: 4) {
            Image(systemName: "text.line.last.and.arrowtriangle.forward")
                .font(.title3)
                .foregroundStyle(WatchTheme.accentGradient)
            Text("Nothing Up Next")
                .font(.footnote.weight(.semibold))
            Text("Swipe a song in an album to add it.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .listRowBackground(Color.clear)
    }
}

private struct NowPlayingRow: View {
    let item: MediaItem
    let isPlaying: Bool

    var body: some View {
        QueueRowLabel(item: item, isCurrent: true, isPlaying: isPlaying)
            .accessibilityValue(isPlaying ? "Playing" : "Paused")
    }
}

private struct QueueRowLabel: View {
    let item: MediaItem
    var isCurrent = false
    var isPlaying = false

    private static let side = (WatchScreen.width * 0.19).rounded()

    var body: some View {
        HStack(spacing: 8) {
            ArtworkView(data: item.artworkData, seed: item.albumTitle + item.artist, cornerRadius: 6, side: Self.side)
                .overlay { if isCurrent { nowPlayingBadge } }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(2)
                Text(item.artist)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    /// The moving speaker over the playing song's cover, where it takes nothing from the title.
    private var nowPlayingBadge: some View {
        Image(systemName: "speaker.wave.3.fill")
            .symbolEffect(.variableColor.iterative, isActive: isPlaying)
            .font(.system(size: Self.side * 0.4, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: Self.side, height: Self.side)
            .background(.black.opacity(0.45), in: WatchTheme.coverShape(radius: 6))
    }
}
