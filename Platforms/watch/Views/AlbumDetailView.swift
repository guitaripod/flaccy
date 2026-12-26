import FlaccyCore
import SwiftUI

struct AlbumDetailView: View {

    @Environment(WatchAudioPlayer.self) private var player
    let album: MediaAlbum
    let onShowNowPlaying: () -> Void
    var onRemoved: () -> Void = {}

    var body: some View {
        List {
            Section {
                CollectionHeader(
                    artwork: album.artworkData, seed: album.id, title: album.artist, items: album.items,
                    onPlay: { start(player.playInOrder) }, onShuffle: { start(player.playShuffled) }
                )
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: WatchScreen.edge, bottom: 4, trailing: WatchScreen.edge))
            }
            Section {
                ForEach(Array(album.items.enumerated()), id: \.element.id) { index, item in
                    Button { play(at: index) } label: {
                        TrackRow(item: item, index: index, isCurrent: player.currentItem == item)
                    }
                    .buttonStyle(.plain)
                    .queueSwipeActions(for: item, player: player)
                    .id(rowIdentity(at: index, of: item))
                }
            }
            Section { QueueCollectionButtons(items: album.items) }
            Section {
                RemoveAlbumButton(album: album)
            } footer: {
                removeFootnote
            }
        }
        .navigationTitle(album.title)
        .artworkWash(of: album.items.first { $0.artworkData != nil })
        .albumRemovalFlow(onRemoved: onRemoved)
        .screenshotScroll(anchor: .bottom)
    }

    /// The first song answers to the `tracks` landmark of `--shot-scroll`;
    /// every other row keeps its own identity.
    private func rowIdentity(at index: Int, of item: MediaItem) -> String {
        index == 0 ? "tracks" : item.id
    }

    private var removeFootnote: some View {
        Text("Frees \(WatchFormat.bytes(AlbumRemoval.footprint(of: [album]))). It stays on your iPhone.")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .textCase(nil)
    }

    private func play(at index: Int) {
        player.play(album.items, startingAt: index)
        onShowNowPlaying()
    }

    private func start(_ play: ([MediaItem]) -> Void) {
        play(album.items)
        onShowNowPlaying()
    }
}

struct TrackRow: View {
    let item: MediaItem
    let index: Int
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 8) {
            if isCurrent {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.caption)
                    .foregroundStyle(WatchTheme.accent)
                    .frame(width: 18)
            } else {
                Text("\(item.trackNumber > 0 ? item.trackNumber : index + 1)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
            }
            Text(item.title)
                .font(.body)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 1)
    }
}
