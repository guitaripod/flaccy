import FlaccyCore
import SwiftUI
import WatchKit

/// An album the library does not have, as much of it as a wrist has room for: its cover, what the critics gave it, why it is
/// here, and the way onto the Wantlist.
struct DiscoverAlbumCard: View {

    @Environment(\.dynamicTypeSize) private var typeSize

    let album: Discover.Leaf

    /// How big the cover is, which leaves the name of the album in sight under it.
    private static let side = (WKInterfaceDevice.current().screenBounds.width * 0.6).rounded()
    private var place: Discover.Place { WatchDiscoverStore.shared.place(of: album) }

    var body: some View {
        VStack(spacing: 6) {
            VStack(spacing: 4) {
                if !typeSize.isAccessibilitySize {
                    DiscoverCover(album: album, size: .page, cornerRadius: 14)
                        .frame(width: Self.side, height: Self.side)
                        .padding(.bottom, 2)
                }
                words
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(album.title) by \(album.credit)"))
            .accessibilityValue(Text(verbatim: spoken))
            wantlist
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
        .padding(.vertical, 4)
    }

    @ViewBuilder private var words: some View {
        Text(album.title)
            .font(.headline)
        Text(album.credit)
            .font(.caption)
            .foregroundStyle(.secondary)
        if album.score > 0 {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) { critics }
                VStack(spacing: 0) { critics }
            }
        }
        if !facts.isEmpty {
            Text(verbatim: facts)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        if let reason {
            Text(verbatim: reason)
                .font(.caption2)
        }
    }

    @ViewBuilder private var critics: some View {
        HStack(spacing: 4) {
            Image(systemName: "star.fill")
                .foregroundStyle(.yellow)
            Text(album.score, format: .number)
                .fontWeight(.bold)
        }
        if album.reviews > 0 {
            Text(verbatim: WatchFormat.reviews(album.reviews))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var wantlist: some View {
        if place.isTheirs {
            Label(place == .held ? "You Own This" : "In Your Library", systemImage: place == .held ? "opticaldisc.fill" : "checkmark")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            let isWanted = place == .wanted
            Button {
                WKInterfaceDevice.current().play(isWanted ? .click : .success)
                WatchDiscoverStore.shared.want(album, !isWanted)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isWanted ? "checkmark" : "plus")
                    Text(WatchFormat.wantlist)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(isWanted ? Color.white.opacity(0.24) : WatchTheme.accent)
            .accessibilityLabel(isWanted ? Text("Remove from Wantlist") : Text("Add to Wantlist"))
        }
    }

    private var facts: String { album.facts.joinedByDots() }

    /// Whose music led to it, which only the album of a day has.
    private var reason: String? {
        album.because.isEmpty ? nil : String(localized: "Because you play \(album.because)")
    }

    private var spoken: String {
        let critics = album.score > 0 ? String(localized: "critics \(album.score) out of 100") : nil
        return [critics, facts.isEmpty ? nil : facts, reason].compactMap(\.self).joined(separator: ", ")
    }
}

/// The album of the day among what is on the watch, as the way to Discover.
struct TodaysAlbumRow: View {

    @Environment(\.isLuminanceReduced) private var isDimmed
    @Environment(\.dynamicTypeSize) private var typeSize

    let album: Discover.Leaf
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Today's Album")
                    .font(.caption2.weight(.bold))
                    .textCase(.uppercase)
                    .foregroundStyle(isDimmed ? Color.secondary : WatchTheme.accent)
                HStack(spacing: 10) {
                    if !typeSize.isAccessibilitySize {
                        DiscoverCover(album: album, size: .row, cornerRadius: 8)
                            .frame(width: 44, height: 44)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(album.title)
                            .font(.headline)
                            .lineLimit(typeSize.isAccessibilitySize ? 4 : 3)
                        Text(album.credit)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                            .minimumScaleFactor(0.85)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 2)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
