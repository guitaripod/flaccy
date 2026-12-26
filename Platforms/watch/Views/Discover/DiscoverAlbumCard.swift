import FlaccyCore
import SwiftUI
import WatchKit

/// An album the library does not have, as much of it as a wrist has room for: its cover, what the critics gave it, why it is
/// here, and the way onto the Wantlist.
struct DiscoverAlbumCard: View {

    @Environment(\.dynamicTypeSize) private var typeSize

    let album: Discover.Leaf

    private var place: Discover.Place { WatchDiscoverStore.shared.place(of: album) }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                if !typeSize.isAccessibilitySize {
                    DiscoverCover(album: album, size: .page, cornerRadius: 12, side: WatchScreen.headCover)
                }
                words
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(album.title) by \(album.credit)"))
            .accessibilityValue(Text(verbatim: spoken))
            wantlist
            story
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 4)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(album.title)
                .font(.headline)
                .lineLimit(typeSize.isAccessibilitySize ? 5 : 3)
                .minimumScaleFactor(0.85)
            Text(album.credit)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
            if album.score > 0 { critics }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What it is and whose music led to it, under the button, for whoever reads on. VoiceOver has heard it above.
    private var story: some View {
        VStack(spacing: 2) {
            if album.score > 0, album.reviews > 0 { Text(verbatim: WatchFormat.reviews(album.reviews)).foregroundStyle(.secondary) }
            if !facts.isEmpty { Text(verbatim: facts).foregroundStyle(.secondary) }
            if let reason { Text(verbatim: reason) }
        }
        .font(.caption2)
        .multilineTextAlignment(.center)
        .accessibilityHidden(true)
    }

    private var critics: some View {
        HStack(spacing: 4) {
            Image(systemName: "star.fill")
                .foregroundStyle(.yellow)
            Text(album.score, format: .number)
                .fontWeight(.bold)
        }
        .font(.caption)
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
                CapsuleLabel(title: Text(WatchFormat.wantlist), symbol: isWanted ? "checkmark" : "plus", height: 44)
                    .foregroundStyle(isWanted ? Color.white : Color.black.opacity(0.85))
                    .background(isWanted ? AnyShapeStyle(.white.opacity(0.24)) : AnyShapeStyle(WatchTheme.accentGradient), in: Capsule())
            }
            .buttonStyle(PressScaleButtonStyle())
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
                        DiscoverCover(album: album, size: .row, cornerRadius: 8, side: WatchScreen.rowCover)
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
