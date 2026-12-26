import FlaccyCore
import SwiftUI

/// Discover on the wrist: the album of the day, and the ten trending. The rest of it is on the phone. A list would snap back
/// to the tall card of the day at every quarter turn of the crown and never let go of it, so the page is a plain scroll.
struct DiscoverView: View {

    let onOpen: (Route) -> Void

    private var store: WatchDiscoverStore { .shared }

    var body: some View {
        ScrollView {
            VStack(spacing: 4) {
                if let today = store.today {
                    heading("Today's Album")
                    DiscoverAlbumCard(album: today)
                        .padding(.horizontal, WatchScreen.edge - 2)
                        .id("today")
                }
                if !store.trending.isEmpty {
                    heading("Trending This Week")
                        .padding(.top, 6)
                    ForEach(Array(store.trending.enumerated()), id: \.element.id) { place, album in
                        Button { onOpen(.discovered(album)) } label: {
                            TrendingRow(rank: place + 1, album: album)
                        }
                        .buttonStyle(PressScaleButtonStyle())
                        .id(place == 0 ? "trending" : album.id)
                    }
                }
            }
            .padding(.horizontal, 2)
        }
        .navigationTitle("Discover")
        .screenshotScroll()
    }

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.footnote.weight(.medium))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, WatchScreen.edge)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One of the trending albums on a page of its own.
struct DiscoveredAlbumView: View {

    let album: Discover.Leaf

    var body: some View {
        ScrollView {
            DiscoverAlbumCard(album: album)
                .padding(.horizontal, WatchScreen.edge)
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
                DiscoverCover(album: album, size: .row, cornerRadius: 7, side: min(38, WatchScreen.rowCover))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(album.title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(typeSize.isAccessibilitySize ? 4 : 3)
                    .minimumScaleFactor(0.85)
                Text(album.credit)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
                    .minimumScaleFactor(0.85)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
