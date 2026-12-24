import FlaccyCore
import SwiftUI

/// The phone's playlists and smart playlists, each showing the songs of it that are on this watch. They are made and
/// changed on the iPhone; a smart playlist follows the iPhone's library as it changes.
struct PlaylistsView: View {

    @Environment(WatchLibraryStore.self) private var store

    let onOpen: (Route) -> Void

    var body: some View {
        Group {
            if store.playlists.isEmpty {
                ContentUnavailableView {
                    Label("No Playlists", systemImage: "music.note.list")
                }
            } else {
                List {
                    ForEach(store.playlists) { playlist in
                        Button { onOpen(.playlist(playlist.id)) } label: {
                            PlaylistRow(playlist: playlist)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listStyle(.carousel)
            }
        }
        .navigationTitle("Playlists")
    }
}

struct PlaylistRow: View {

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isLuminanceReduced) private var isDimmed

    let playlist: WatchPlaylist

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: playlist.isSmart ? "gearshape" : "music.note.list")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(isDimmed ? AnyShapeStyle(Color.secondary) : AnyShapeStyle(WatchTheme.accentGradient))
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name)
                    .font(.headline)
                    .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                Text(WatchFormat.songs(playlist.items.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: playlist.name))
        .accessibilityValue(playlist.isSmart ? Text("Smart Playlist, \(WatchFormat.songs(playlist.items.count))") : Text(verbatim: WatchFormat.songs(playlist.items.count)))
    }
}

struct PlaylistDetailView: View {

    @Environment(WatchLibraryStore.self) private var store
    @Environment(WatchAudioPlayer.self) private var player

    let id: String
    let onShowNowPlaying: () -> Void

    private var playlist: WatchPlaylist? {
        store.playlists.first { $0.id == id }
    }

    var body: some View {
        Group {
            if let playlist {
                list(playlist)
            } else {
                ContentUnavailableView {
                    Label("No Playlists", systemImage: "music.note.list")
                }
            }
        }
        .navigationTitle(playlist?.name ?? "")
    }

    private func list(_ playlist: WatchPlaylist) -> some View {
        List {
            Section {
                header(playlist)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
            Section {
                ForEach(Array(playlist.items.enumerated()), id: \.element.id) { index, item in
                    Button { play(playlist, at: index) } label: {
                        PlaylistTrackRow(item: item, isCurrent: player.currentItem == item)
                    }
                    .buttonStyle(.plain)
                    .id(index == 0 ? "tracks" : item.id)
                }
            } footer: {
                footnote(playlist)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .textCase(nil)
            }
        }
        .screenshotScroll(anchor: .top)
    }

    private func footnote(_ playlist: WatchPlaylist) -> Text {
        playlist.isSmart ? Text("Kept up to date by your iPhone. Shows the songs on this watch.") : Text("Shows the songs on this watch.")
    }

    private func header(_ playlist: WatchPlaylist) -> some View {
        VStack(spacing: 6) {
            Image(systemName: playlist.isSmart ? "gearshape" : "music.note.list")
                .font(.title2)
                .foregroundStyle(WatchTheme.accentGradient)
                .accessibilityHidden(true)
            Text(playlist.name)
                .font(.headline)
                .multilineTextAlignment(.center)
                .lineLimit(3)
            Text(verbatim: [WatchFormat.songs(playlist.items.count), WatchFormat.runtime(playlist.totalDuration)].joinedByDots())
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button { play(playlist, at: 0) } label: {
                    Label("Play", systemImage: "play.fill")
                }
                Button { playShuffled(playlist) } label: {
                    Image(systemName: "shuffle")
                }
                .accessibilityLabel(Text("Shuffle"))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .tint(WatchTheme.accent)
            .padding(.top, 2)
        }
        .padding(.vertical, 4)
    }

    private func play(_ playlist: WatchPlaylist, at index: Int) {
        player.play(playlist.items, startingAt: index)
        onShowNowPlaying()
    }

    private func playShuffled(_ playlist: WatchPlaylist) {
        guard !playlist.items.isEmpty else { return }
        if !player.shuffleEnabled { player.toggleShuffle() }
        player.play(playlist.items, startingAt: Int.random(in: playlist.items.indices))
        onShowNowPlaying()
    }
}

struct PlaylistTrackRow: View {

    @Environment(\.dynamicTypeSize) private var typeSize

    let item: MediaItem
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 8) {
            if isCurrent {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.caption)
                    .foregroundStyle(WatchTheme.accent)
                    .frame(width: 18)
                    .accessibilityLabel(Text("Now Playing"))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.body)
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                Text(item.artist)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 1)
    }
}
