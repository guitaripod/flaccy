import MidgarCore
import UIKit

/// The light behind every TV screen: two soft pools in the colours of a cover, over a ground that is nearly black, moving so
/// slowly that nothing on the screen stands still for a panel to remember.
final class TVBackdropView: UIView {

    private let ground = CAGradientLayer()
    private let high = CAGradientLayer()
    private let low = CAGradientLayer()
    private var shownKey: String?
    private var wantedKey: String?
    private static let drift: CFTimeInterval = 46

    var strength: CGFloat = 0.55 {
        didSet { if strength != oldValue { shownKey = nil } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = TVColor.ground
        for pool in [high, low] {
            pool.type = .radial
            pool.startPoint = CGPoint(x: 0.5, y: 0.5)
            pool.endPoint = CGPoint(x: 1, y: 1)
            layer.addSublayer(pool)
        }
        ground.colors = [UIColor.clear.cgColor, TVColor.ground.withAlphaComponent(0.75).cgColor]
        layer.addSublayer(ground)
        show(TVColor.brand, key: "", animated: false)
        NotificationCenter.default.addObserver(
            self, selector: #selector(resumeDrift), name: UIApplication.didBecomeActiveNotification, object: nil
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ground.frame = bounds
        let side = bounds.width
        high.frame = CGRect(x: -side * 0.25, y: -side * 0.42, width: side * 1.1, height: side * 0.95)
        low.frame = CGRect(x: side * 0.35, y: bounds.height - side * 0.42, width: side, height: side * 0.8)
        CATransaction.commit()
        resumeDrift()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        resumeDrift()
    }

    /// Takes a cover's colours. The same `key` twice does nothing, so a screen may say what it shows as often as it likes.
    func show(_ palette: ArtworkPalette, key: String, animated: Bool = true) {
        wantedKey = key
        guard key != shownKey else { return }
        shownKey = key
        let colors = palette.colors
        apply(colors.first ?? .black, share: strength, to: high, animated: animated)
        apply(colors.count > 2 ? colors[2] : colors.last ?? .black, share: strength * 0.7, to: low, animated: animated)
    }

    /// Takes the colours of an album's cover once it is read, unless something else was asked for meanwhile. An album without a cover
    /// leaves the light as it is.
    func show(albumTitle: String, artist: String) {
        let key = "\(albumTitle)\u{0}\(artist)"
        wantedKey = key
        guard key != shownKey else { return }
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: albumTitle, artist: artist) { [weak self] image in
            guard let image else { return }
            ArtworkPaletteExtractor.palette(for: image, cacheKey: key, fallbackSeed: key) { palette in
                guard self?.wantedKey == key else { return }
                self?.show(palette, key: key)
            }
        }
    }

    private func apply(_ color: UIColor, share: CGFloat, to pool: CAGradientLayer, animated: Bool) {
        let tone = color.toned()
        let colors = [tone.withAlphaComponent(share).cgColor, tone.withAlphaComponent(share * 0.35).cgColor, tone.withAlphaComponent(0).cgColor]
        if animated {
            let change = CABasicAnimation(keyPath: "colors")
            change.preferredFrameRateRange = MidgarFrameRate.motion.range()
            change.fromValue = pool.presentation()?.colors ?? pool.colors
            change.toValue = colors
            change.duration = 1.2
            change.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            pool.add(change, forKey: "colors")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pool.colors = colors
        pool.locations = [0, 0.45, 1]
        CATransaction.commit()
    }

    @objc private func resumeDrift() {
        guard window != nil, !UIAccessibility.isReduceMotionEnabled else {
            high.removeAnimation(forKey: "drift")
            low.removeAnimation(forKey: "drift")
            return
        }
        drift(high, by: CGSize(width: 180, height: 110))
        drift(low, by: CGSize(width: -220, height: -90))
    }

    private func drift(_ pool: CALayer, by offset: CGSize) {
        guard pool.animation(forKey: "drift") == nil else { return }
        let move = CABasicAnimation(keyPath: "transform.translation")
        move.preferredFrameRateRange = MidgarFrameRate.drift.range()
        move.fromValue = CGSize.zero
        move.toValue = offset
        move.duration = Self.drift
        move.autoreverses = true
        move.repeatCount = .infinity
        move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        pool.add(move, forKey: "drift")
    }
}

private extension UIColor {
    /// The hue of a cover at a brightness white words stay readable on.
    func toned() -> UIColor {
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        guard getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) else { return self }
        return UIColor(hue: hue, saturation: min(saturation, 0.85), brightness: min(max(brightness, 0.35), 0.7), alpha: 1)
    }
}
