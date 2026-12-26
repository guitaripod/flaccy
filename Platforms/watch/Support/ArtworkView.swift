import SwiftUI

/// A cover, or a gradient of the album's own with a note on it until there is one, `side` points across.
struct ArtworkView: View {

    let data: Data?
    let seed: String
    var cornerRadius: CGFloat = 12
    let side: CGFloat

    var body: some View {
        ArtworkFill(data: data, seed: seed, points: side) {
            Image(systemName: "music.note")
                .font(.system(size: side * 0.4, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
        }
        .frame(width: side, height: side)
        .clipShape(WatchTheme.coverShape(radius: cornerRadius))
    }
}

/// A cover filling whatever space it is given, decoded for `points` across.
struct ArtworkFill<Placeholder: View>: View {

    @Environment(\.displayScale) private var scale

    let data: Data?
    let seed: String
    let points: CGFloat
    @ViewBuilder let placeholder: Placeholder

    @State private var loaded: (key: String, image: UIImage)?

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    WatchTheme.placeholderGradient(seed: seed)
                    if data == nil { placeholder }
                }
            }
            .clipped()
            .task(id: key) { await load() }
    }

    private var pixels: Int { Int((points * scale).rounded(.up)) }

    private var key: String? {
        data.map { ArtworkImages.key(seed: seed, data: $0, pixels: pixels) }
    }

    private var image: UIImage? {
        guard let key else { return nil }
        return ArtworkImages.cached(key) ?? (loaded?.key == key ? loaded?.image : nil)
    }

    private func load() async {
        guard let key, let data, image == nil else { return }
        guard let decoded = await ArtworkImages.image(for: key, data: data, pixels: pixels), !Task.isCancelled else { return }
        loaded = (key, decoded)
    }
}
