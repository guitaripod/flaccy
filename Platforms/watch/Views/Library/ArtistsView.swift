import FlaccyCore
import SwiftUI

struct ArtistsView: View {

    @Environment(WatchLibraryStore.self) private var store
    @Environment(PendingRemovals.self) private var pending

    let onOpen: (Route) -> Void

    var body: some View {
        let artists = MediaArtist.artists(of: pending.visible(store.albums))
        Group {
            if artists.isEmpty {
                ContentUnavailableView {
                    Label("No Artists", systemImage: "music.mic")
                }
            } else {
                List {
                    ForEach(artists) { artist in
                        Button { onOpen(.artist(artist.name)) } label: {
                            ArtistRow(artist: artist)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listStyle(.carousel)
            }
        }
        .navigationTitle("Artists")
    }
}

struct ArtistRow: View {

    @Environment(\.dynamicTypeSize) private var typeSize

    let artist: MediaArtist

    var body: some View {
        HStack(spacing: 10) {
            if !typeSize.isAccessibilitySize {
                ArtworkView(data: artist.albums.lazy.compactMap(\.artworkData).first, seed: artist.name, cornerRadius: 20)
                    .frame(width: 40, height: 40)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(artist.name)
                    .font(.headline)
                    .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                Text(WatchFormat.albums(artist.albums.count))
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
        .accessibilityLabel(Text(verbatim: artist.name))
        .accessibilityValue(Text(verbatim: WatchFormat.albums(artist.albums.count)))
    }
}

struct ArtistAlbumsView: View {

    @Environment(WatchLibraryStore.self) private var store
    @Environment(PendingRemovals.self) private var pending
    @Environment(\.dismiss) private var dismiss

    let artist: String
    let onOpen: (Route) -> Void

    var body: some View {
        let albums = MediaArtist.named(artist, in: pending.visible(store.albums))?.albums ?? []
        List {
            ForEach(albums) { album in
                AlbumListRow(album: album) { onOpen(.album(album)) }
            }
        }
        .listStyle(.carousel)
        .navigationTitle(artist)
        .albumRemovalFlow()
        .onChange(of: albums.isEmpty) { _, isEmpty in
            if isEmpty { dismiss() }
        }
    }
}
