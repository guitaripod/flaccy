import AppKit
import FlaccyCore

/// Artwork-palette gradient backdrop: a diagonal color field under a
/// readability scrim, crossfaded when the palette changes. `vivid` mode (the
/// whole-window library wash) boosts the palette's saturation and lift so even
/// dark covers throw a captivating colored glow; the default subtle mode sits
/// behind a single page. Both follow the window's appearance: a deep stage-lit
/// field in dark mode, and in light mode the pastel `CoverWash` makes of each
/// color, since a dark cover's own colors turn a light page grey.
/// Port of the iOS AmbientPaletteBackdropView.
final class AmbientBackdropView: NSView {

    private let gradientLayer = CAGradientLayer()
    private let glowLayer = CAGradientLayer()
    private let scrimLayer = CAGradientLayer()
    private let vivid: Bool
    private var currentPalette: ArtworkPalette

    private static let crossfadeDuration: CFTimeInterval = 0.8

    init(vivid: Bool = false) {
        self.vivid = vivid
        self.currentPalette = ArtworkPaletteExtractor.fallbackPalette(seed: "flaccy")
        super.init(frame: .zero)
        wantsLayer = true

        gradientLayer.startPoint = CGPoint(x: 0.06, y: 1)
        gradientLayer.endPoint = CGPoint(x: 0.94, y: 0)
        layer?.addSublayer(gradientLayer)

        // Vivid mode adds a soft radial glow of the dominant color rising from
        // the bottom (where the now-playing bar lives), like a stage wash.
        if vivid {
            glowLayer.type = .radial
            glowLayer.startPoint = CGPoint(x: 0.5, y: -0.15)
            glowLayer.endPoint = CGPoint(x: 1.35, y: 1.0)
            layer?.addSublayer(glowLayer)
        }

        scrimLayer.locations = vivid ? [0, 0.7, 1] : [0, 0.5, 1]
        layer?.addSublayer(scrimLayer)

        refresh(animated: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(_ palette: ArtworkPalette, animated: Bool) {
        currentPalette = palette
        refresh(animated: animated)
    }

    /// Re-resolves every appearance-dependent layer against the effective
    /// appearance; `layer` CGColors don't auto-adapt, so this also runs on every
    /// light/dark switch.
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh(animated: false)
    }

    private func refresh(animated: Bool) {
        let dark = effectiveAppearance.isDark
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? Self.crossfadeDuration : 0)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        if !animated { CATransaction.setDisableActions(true) }
        layer?.backgroundColor = NSColor.flaccyWindowBackground.cgColor(for: effectiveAppearance)
        dressForTheme()
        gradientLayer.colors = fieldColors(from: currentPalette, dark: dark)
        scrimLayer.colors = scrimColors(dark: dark)
        if vivid {
            let dominant = dominant(of: currentPalette)
            let d = dark ? boosted(dominant) : pastel(of: dominant, lift: 0.7)
            let peak: CGFloat = dark ? 0.55 : 0.50
            glowLayer.colors = [
                d.withAlphaComponent(peak).cgColor,
                d.withAlphaComponent(peak * 0.4).cgColor,
                d.withAlphaComponent(0.0).cgColor,
            ]
            glowLayer.locations = [0, 0.45, 1]
        }
        CATransaction.commit()
    }

    /// Under a theme the window is the theme's own color: the cover's field
    /// of color and its veil go, and the glow rising from the transport bar
    /// stays only where the theme asks for one.
    private func dressForTheme() {
        let painted = ThemePalettes.isPainting
        gradientLayer.isHidden = painted
        scrimLayer.isHidden = painted
        glowLayer.isHidden = painted && !WornTheme.look.glow
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        glowLayer.frame = bounds
        scrimLayer.frame = bounds
        CATransaction.commit()
    }

    /// The readability scrim: a black veil that deepens the field in dark mode,
    /// a white veil that lifts it toward the light window background in light
    /// mode.
    private func scrimColors(dark: Bool) -> [CGColor] {
        let base: NSColor = dark ? .black : .white
        let alphas: [CGFloat]
        if vivid {
            alphas = dark ? [0.40, 0.34, 0.46] : [0.34, 0.26, 0.42]
        } else {
            alphas = [0.82, 0.55, 0.30]
        }
        return alphas.map { base.withAlphaComponent($0).cgColor }
    }

    private func dominant(of palette: ArtworkPalette) -> NSColor {
        palette.colors.first ?? NSColor(white: 0.15, alpha: 1)
    }

    /// Lifts a (often dark) cover color into a saturated, mid-bright glow color. A grey keeps to grey: it has no hue of its
    /// own, and the one it would be given is red.
    private func boosted(_ color: NSColor) -> NSColor {
        let rgb = color.usingColorSpace(.deviceRGB) ?? color
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        rgb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        // Floor keeps dark covers visible; the hard ceiling bounds composited
        // luminance so a bright/white cover can never flash-bang the window.
        let leastSaturation = 0.55 * min(s / 0.1, 1)
        return NSColor(hue: h, saturation: min(max(s, leastSaturation), 0.88), brightness: min(max(b, 0.30), 0.42), alpha: 1)
    }

    private func fieldColors(from palette: ArtworkPalette, dark: Bool) -> [CGColor] {
        var colors = palette.colors
        while colors.count < 4 {
            colors.append(colors.last ?? NSColor(white: 0.15, alpha: 1))
        }
        return colors.prefix(4).map { color in
            guard dark else { return pastel(of: color, lift: CoverWash.lift).cgColor }
            return dimmed(vivid ? boosted(color) : color, to: vivid ? 0.55 : 0.6).cgColor
        }
    }

    private func dimmed(_ color: NSColor, to share: Double) -> NSColor {
        Self.color(Self.channels(of: color) * share)
    }

    private func pastel(of color: NSColor, lift: Double) -> NSColor {
        Self.color(CoverWash.pastel(of: Self.channels(of: color), lift: lift))
    }

    private static func channels(of color: NSColor) -> SIMD3<Double> {
        let rgb = color.usingColorSpace(.deviceRGB) ?? color
        return SIMD3(Double(rgb.redComponent), Double(rgb.greenComponent), Double(rgb.blueComponent))
    }

    private static func color(_ channels: SIMD3<Double>) -> NSColor {
        NSColor(red: channels.x, green: channels.y, blue: channels.z, alpha: 1)
    }
}
