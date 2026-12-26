import FlaccyCore
import SwiftUI

/// The cover from edge to edge behind a screen's controls: clear under the clock, sinking into its own dark tint where
/// the words and buttons stand, so white text reads on any cover. Black while the wrist is down.
struct ArtworkBackdrop: View {

    @Environment(\.isLuminanceReduced) private var isDimmed

    let data: Data?
    let seed: String
    let look: CoverLook?
    /// How much of the foot of the screen the controls take.
    var controlsHeight: CGFloat = 160

    private static let fade: CGFloat = 0.28

    var body: some View {
        if isDimmed {
            Color.black
        } else {
            GeometryReader { proxy in
                ArtworkFill(data: data, seed: seed, points: max(proxy.size.width, proxy.size.height)) { EmptyView() }
                    .overlay { shade(height: proxy.size.height) }
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)
        }
    }

    private func shade(height: CGFloat) -> some View {
        let clear = height > 0 ? max(0.12, 1 - controlsHeight / height) : 0.3
        return LinearGradient(
            stops: [
                .init(color: ink.opacity(depth(0.35, onPale: 0.8)), location: 0),
                .init(color: ink.opacity(depth(0.18, onPale: 0.66)), location: clear * 0.8),
                .init(color: ink.opacity(depth(0.42, onPale: 0.74)), location: clear),
                .init(color: ink.opacity(depth(0.84, onPale: 0.9)), location: min(0.95, clear + Self.fade)),
                .init(color: ink.opacity(0.94), location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// How deep the shade lies over a black cover and over a white one, and in between for the rest.
    private func depth(_ onDark: Double, onPale: Double) -> Double {
        onDark + (onPale - onDark) * (look?.lightness ?? 1)
    }

    private var ink: Color { look?.tint?.color(brightness: 0.14) ?? Color(white: 0.06) }
}

extension View {

    /// Washes a page about an album or a playlist in the colour of its cover.
    func artworkWash(of item: MediaItem?) -> some View {
        modifier(ArtworkWash(item: item))
    }
}

private struct ArtworkWash: ViewModifier {

    @Environment(\.isLuminanceReduced) private var isDimmed

    let item: MediaItem?

    @State private var tint: ArtworkTint?

    func body(content: Content) -> some View {
        content
            .containerBackground(for: .navigation) {
                if let tint, !isDimmed { tint.gradient } else { Color.black }
            }
            .task(id: item?.id) {
                guard let item else { return }
                let found = await CoverLooks.shared.look(of: item).tint
                withAnimation(.easeInOut(duration: 0.4)) { tint = found }
            }
    }
}
