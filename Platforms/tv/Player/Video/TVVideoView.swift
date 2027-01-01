#if FLACCY_MUSIC_VIDEO
import AVFoundation
import UIKit

/// The video behind the player, edge to edge, with shades that keep the words on it readable: one at the foot for the song and
/// its controls, one at the side for an open panel, and under the library's tabs a small one at the top.
final class TVVideoView: UIView {

    private final class Picture: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    private final class Shade: UIView {
        override static var layerClass: AnyClass { CAGradientLayer.self }

        convenience init(_ colors: [CGFloat], _ locations: [NSNumber]) {
            self.init(frame: .zero)
            guard let gradient = layer as? CAGradientLayer else { return }
            gradient.colors = colors.map { UIColor(white: 0, alpha: $0).cgColor }
            gradient.locations = locations
        }

        func run(from start: CGPoint, to end: CGPoint) {
            guard let gradient = layer as? CAGradientLayer else { return }
            gradient.startPoint = start
            gradient.endPoint = end
        }
    }

    /// The share of a video that may be cut off to fill the screen; one of another shape stands whole in the middle.
    private static let mostCut = 0.4

    private let picture = Picture()
    private let foot = Shade([0, 0.56, 0.9], [0, 0.4, 1])
    private let side = Shade([0, 0.62, 0.8], [0, 0.26, 1])
    private let top = Shade([0.6, 0], [0, 1])
    private let hasTabs: Bool

    var playerLayer: AVPlayerLayer { picture.playerLayer }

    init(hasTabs: Bool) {
        self.hasTabs = hasTabs
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        alpha = 0
        picture.alpha = 0
        side.alpha = 0
        top.isHidden = !hasTabs
        add(picture, side, foot, top)
        picture.pin(to: self)
        NSLayoutConstraint.activate([
            foot.leadingAnchor.constraint(equalTo: leadingAnchor),
            foot.trailingAnchor.constraint(equalTo: trailingAnchor),
            foot.bottomAnchor.constraint(equalTo: bottomAnchor),
            foot.heightAnchor.constraint(equalTo: heightAnchor, multiplier: 0.74),
            side.topAnchor.constraint(equalTo: topAnchor),
            side.bottomAnchor.constraint(equalTo: bottomAnchor),
            side.trailingAnchor.constraint(equalTo: trailingAnchor),
            side.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.64),
            top.topAnchor.constraint(equalTo: topAnchor),
            top.leadingAnchor.constraint(equalTo: leadingAnchor),
            top.trailingAnchor.constraint(equalTo: trailingAnchor),
            top.heightAnchor.constraint(equalToConstant: 210),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let isMirrored = effectiveUserInterfaceLayoutDirection == .rightToLeft
        side.run(from: CGPoint(x: isMirrored ? 1 : 0, y: 0.5), to: CGPoint(x: isMirrored ? 0 : 1, y: 0.5))
        foot.run(from: CGPoint(x: 0.5, y: 0), to: CGPoint(x: 0.5, y: 1))
        top.run(from: CGPoint(x: 0.5, y: 0), to: CGPoint(x: 0.5, y: 1))
    }

    /// Fills the screen with a video of `size` unless too much of it would be lost.
    func fit(_ size: CGSize) {
        guard size.width > 0, size.height > 0, bounds.height > 0 else { return }
        let shapes = [size.width / size.height, bounds.width / bounds.height].sorted()
        playerLayer.videoGravity = 1 - shapes[0] / shapes[1] <= Self.mostCut ? .resizeAspectFill : .resizeAspect
    }

    func showPicture(_ shows: Bool, duration: TimeInterval) {
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]) {
            self.picture.alpha = shows ? 1 : 0
        }
    }

    /// How dark it is under what stands on the video right now.
    func shade(foot: Bool, side: Bool) {
        self.foot.alpha = foot ? 1 : 0
        self.side.alpha = side ? 1 : 0
        top.alpha = foot ? 1 : 0
    }
}
#endif
