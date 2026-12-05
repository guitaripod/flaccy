import FlaccyCore
import SwiftUI

/// A genre on the watch and the albums filed under it, grouped by the same rules as the phone's Genres list
/// (`Genres`), so a genre holds the same albums on the wrist as on the phone, narrowed to the ones on the watch.
struct GenreShelf: Identifiable, Hashable {

    let key: String
    let name: String
    let albums: [MediaAlbum]

    var id: String { key }

    static func shelves(from albums: [MediaAlbum], tags: [String: String]) -> [GenreShelf] {
        guard !tags.isEmpty else { return [] }
        let tagged = albums.map { Genres.Album(tag: tags[$0.id], artists: [$0.artist]) }
        return Genres.group(tagged)
            .map { group in
                GenreShelf(
                    key: group.key,
                    name: group.name,
                    albums: group.members.map { albums[$0] }
                        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                )
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

struct GenresView: View {

    @Environment(WatchLibraryStore.self) private var store
    @Environment(PendingRemovals.self) private var pending

    let onOpen: (Route) -> Void

    var body: some View {
        let shelves = GenreShelf.shelves(from: pending.visible(store.albums), tags: store.genreTags)
        Group {
            if shelves.isEmpty {
                ContentUnavailableView {
                    Label("No Genres Yet", systemImage: "guitars")
                }
            } else {
                List {
                    ForEach(shelves) { shelf in
                        Button { onOpen(.genre(shelf.key)) } label: {
                            GenreRow(shelf: shelf)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listStyle(.carousel)
            }
        }
        .navigationTitle("Genres")
    }
}

struct GenreRow: View {

    @Environment(\.dynamicTypeSize) private var typeSize

    let shelf: GenreShelf

    var body: some View {
        HStack(spacing: 10) {
            if !typeSize.isAccessibilitySize {
                ArtworkView(data: shelf.albums.lazy.compactMap(\.artworkData).first, seed: shelf.name, cornerRadius: 8)
                    .frame(width: 40, height: 40)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: shelf.name)
                    .font(.headline)
                    .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                Text(WatchFormat.albums(shelf.albums.count))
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
        .accessibilityLabel(Text(verbatim: shelf.name))
        .accessibilityValue(Text(verbatim: WatchFormat.albums(shelf.albums.count)))
    }
}

struct GenreAlbumsView: View {

    @Environment(WatchLibraryStore.self) private var store
    @Environment(PendingRemovals.self) private var pending
    @Environment(\.dismiss) private var dismiss

    let key: String
    let onOpen: (Route) -> Void

    var body: some View {
        let shelf = GenreShelf.shelves(from: pending.visible(store.albums), tags: store.genreTags).first { $0.key == key }
        let albums = shelf?.albums ?? []
        List {
            ForEach(albums) { album in
                AlbumListRow(album: album) { onOpen(.album(album)) }
            }
        }
        .listStyle(.carousel)
        .navigationTitle(Text(verbatim: shelf?.name ?? ""))
        .albumRemovalFlow()
        .onChange(of: albums.isEmpty) { _, isEmpty in
            if isEmpty { dismiss() }
        }
    }
}
