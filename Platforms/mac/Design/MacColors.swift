import AppKit

/// Semantic colors for the mac app's chrome surfaces, adaptive across the aqua
/// and dark-aqua appearances. Screens rendered over dark album-art backdrops
/// force `.darkAqua` and intentionally keep pure-white foregrounds via
/// `onArtwork`; every other (system-appearance) surface routes through the
/// adaptive members here so it reads correctly in both light and dark mode.
enum MacColors {

    static let primaryLabel = NSColor.labelColor
    static let secondaryLabel = NSColor.secondaryLabelColor
    static let tertiaryLabel = NSColor.tertiaryLabelColor
    static let quaternaryLabel = NSColor.quaternaryLabelColor
    static let separator = NSColor.separatorColor

    /// A neutral film that reads correctly in both appearances: a light veil in
    /// dark mode, a dark veil in light mode. Pass a distinct `light` alpha when
    /// the dark-mode weight would be too heavy against a bright background.
    /// AppKit resolves the color on whichever thread draws it, so the provider
    /// is `@Sendable` and carries no actor isolation.
    static func fill(_ darkAlpha: CGFloat, light lightAlpha: CGFloat? = nil) -> NSColor {
        let resolvedLight = lightAlpha ?? darkAlpha
        return NSColor(name: nil) { @Sendable appearance in
            appearance.isDark
                ? NSColor.white.withAlphaComponent(darkAlpha)
                : NSColor.black.withAlphaComponent(resolvedLight)
        }
    }

    /// The ground of a card that lies on a page: the veil of `fill` on a dark page, and frosted white on a light one, where
    /// a dark veil turns the page's own colour into a dirty grey.
    static func card(_ darkAlpha: CGFloat, light lightAlpha: CGFloat = 0.6) -> NSColor {
        NSColor(name: nil) { @Sendable appearance in
            NSColor.white.withAlphaComponent(appearance.isDark ? darkAlpha : lightAlpha)
        }
    }

    /// The hairline around such a card. On a light page it is what sets the white card off from a page that is nearly white
    /// itself, so a card that has none on a dark page still asks for it, with 0.
    static func cardEdge(_ darkAlpha: CGFloat = 0) -> NSColor {
        fill(darkAlpha, light: 0.07)
    }

    /// Pure-white foreground for content laid over dark album-art backdrops,
    /// where the surface is dark regardless of the system appearance.
    static func onArtwork(_ alpha: CGFloat = 1) -> NSColor {
        NSColor.white.withAlphaComponent(alpha)
    }

    /// Flaccy's cyan for marks and words on a page: as pale as the brand on a dark one, a deep teal on a light one, where
    /// the pale one can hardly be seen.
    static let lossless = NSColor(name: nil) { @Sendable appearance in
        appearance.isDark
            ? NSColor(red: 0.45, green: 0.86, blue: 0.92, alpha: 1)
            : NSColor(red: 0.0, green: 0.42, blue: 0.5, alpha: 1)
    }

    /// A system colour for small words: on a light page the darker one Apple keeps for increased contrast, since plain
    /// green, orange and teal can hardly be read there.
    static func words(in color: NSColor) -> NSColor {
        NSColor(name: nil) { @Sendable appearance in
            guard !appearance.isDark, let strong = NSAppearance(named: .accessibilityHighContrastAqua) else { return color }
            var deep = color
            strong.performAsCurrentDrawingAppearance { deep = color.usingColorSpace(.sRGB) ?? color }
            return deep
        }
    }

    /// An accent taken from a cover and made bright for a dark page, for words that also have to be read on a light one.
    static func words(inAccent accent: NSColor) -> NSColor {
        NSColor(name: nil) { @Sendable appearance in
            guard !appearance.isDark, let color = accent.usingColorSpace(.sRGB) else { return accent }
            return NSColor(
                hue: color.hueComponent, saturation: min(color.saturationComponent * 1.6, 1),
                brightness: min(color.brightnessComponent, 0.5), alpha: 1
            )
        }
    }
}

extension NSAppearance {
    nonisolated var isDark: Bool {
        bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}

extension NSColor {

    /// A cover's main colour, light enough to read on the dark page it makes and as a selected chip.
    var readableOnDark: NSColor {
        let rgb = usingColorSpace(.sRGB) ?? self
        return NSColor(hue: rgb.hueComponent, saturation: min(rgb.saturationComponent, 0.5), brightness: max(rgb.brightnessComponent, 0.9), alpha: 1)
    }
}
