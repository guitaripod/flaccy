#if WIDGET_EXTENSION || DEBUG
import SwiftUI
import WidgetKit

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// A cover the app left in the shelf, or the entry's glyph on a soft square when there is none.
struct WidgetArtworkView: View {

    let file: String?
    let glyph: String
    var cornerRadius: CGFloat = 10

    var body: some View {
        Group {
            if let image = Self.image(named: file) {
                image
                    .resizable()
                    .widgetAccentedRenderingMode(.accentedDesaturated)
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(
                        colors: [Color.white.opacity(0.22), Color.white.opacity(0.1)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                    GeometryReader { proxy in
                        Image(systemName: glyph)
                            .font(.system(size: min(proxy.size.width, proxy.size.height) * 0.36, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
        }
    }

    static func image(named file: String?) -> Image? {
        guard let file, let url = WidgetShelfStore.artworkURL(named: file) else { return nil }
        #if canImport(UIKit)
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        return Image(uiImage: image)
        #else
        guard let image = NSImage(contentsOf: url) else { return nil }
        return Image(nsImage: image)
        #endif
    }
}

/// The backdrop the song's cover suggests: its own hue at a fixed depth, so a near-black cover still lends the widget
/// its colour and a pale one never washes out the white type; Flaccy's night grey before anything has played, and
/// a neutral grey for a cover with no colour to speak of.
struct WidgetBackdrop: View {

    let tint: WidgetTint?

    var body: some View {
        LinearGradient(colors: colours, startPoint: .top, endPoint: .bottom)
    }

    private var colours: [Color] {
        guard let tint else { return [Color(red: 0.16, green: 0.16, blue: 0.19), Color(red: 0.07, green: 0.07, blue: 0.09)] }
        let hsb = Self.hsb(tint)
        let saturation = hsb.saturation < 0.08 ? 0 : min(max(hsb.saturation, 0.45), 0.8)
        return [
            Color(hue: hsb.hue, saturation: saturation, brightness: 0.42),
            Color(hue: hsb.hue, saturation: saturation, brightness: 0.2),
        ]
    }

    private static func hsb(_ tint: WidgetTint) -> (hue: Double, saturation: Double, brightness: Double) {
        let high = max(tint.red, tint.green, tint.blue)
        let low = min(tint.red, tint.green, tint.blue)
        let range = high - low
        guard high > 0, range > 0 else { return (0, 0, high) }
        let hue: Double
        switch high {
        case tint.red: hue = ((tint.green - tint.blue) / range).truncatingRemainder(dividingBy: 6)
        case tint.green: hue = (tint.blue - tint.red) / range + 2
        default: hue = (tint.red - tint.green) / range + 4
        }
        let turned = hue / 6
        return (turned < 0 ? turned + 1 : turned, range / high, high)
    }
}
#endif
