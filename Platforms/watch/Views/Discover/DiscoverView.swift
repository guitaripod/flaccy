import FlaccyCore
import SwiftUI

/// Discover on the wrist: the album of the day, and the ten trending. The rest of it is on the phone.
struct DiscoverView: View {

    let onOpen: (Route) -> Void

    private var store: WatchDiscoverStore { .shared }

    var body: some View {
        List {
            if let today = store.today {
                Section("Today's Album") {
                    DiscoverAlbumCard(album: today)
                        .listRowBackground(Color.clear)
                        .id("today")
                }
            }
            if !store.trending.isEmpty {
                Section("Trending This Week") {
                    ForEach(Array(store.trending.enumerated()), id: \.element.id) { place, album in
                        Button { onOpen(.discovered(album)) } label: {
                            TrendingRow(rank: place + 1, album: album)
                        }
                        .buttonStyle(.plain)
                        .id(place == 0 ? "trending" : album.id)
                    }
                }
            }
        }
        .navigationTitle("Discover")
        .screenshotScroll()
    }
}

/// One of the trending albums on a page of its own.
struct DiscoveredAlbumView: View {

    let album: Discover.Leaf

    var body: some View {
        ScrollView {
            DiscoverAlbumCard(album: album)
                .id("album")
        }
        .navigationTitle(album.title)
        .screenshotScroll()
    }
}

/// An album of the trending list. VoiceOver hears it as one: its place, its title and who made it.
private struct TrendingRow: View {

    @Environment(\.dynamicTypeSize) private var typeSize

    let rank: Int
    let album: Discover.Leaf

    var body: some View {
        HStack(spacing: 7) {
            Text(rank, format: .number)
                .font(.footnote.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(minWidth: 16)
            if !typeSize.isAccessibilitySize {
                DiscoverCover(album: album, size: .row, cornerRadius: 7)
                    .frame(width: 38, height: 38)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(album.title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                    .minimumScaleFactor(0.85)
                Text(album.credit)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
