import FlaccyCore
import UIKit

/// Lets the cover of the music in hand be picked up and thrown at a place: it follows the finger, the places open up to it, and
/// it lands on the one under it or the one it was thrown at, or springs back. A tap on a place sends the cover the same way.
final class PlayOnCoverThrow: NSObject, UIGestureRecognizerDelegate {

    /// The tiles the cover can land on now; with none it cannot be picked up.
    var places: () -> [PlayOnPlaceTile] = { [] }
    /// The person let the cover go on a tile.
    var onLand: (PlayOnPlaceTile) -> Void = { _ in }

    private let cover: UIImageView
    private let stage: UIView
    private let pan = UIPanGestureRecognizer()
    private let lift = UIImpactFeedbackGenerator(style: .medium)
    private let over = UISelectionFeedbackGenerator()
    private var carried: UIView?
    private var grip = CGPoint.zero

    private static let landedScale: CGFloat = 0.26

    init(cover: UIImageView, stage: UIView) {
        self.cover = cover
        self.stage = stage
        super.init()
        pan.addTarget(self, action: #selector(panned))
        pan.delegate = self
        pan.maximumNumberOfTouches = 1
        cover.isUserInteractionEnabled = true
        cover.addGestureRecognizer(pan)
        cover.liftsUnderPointer(cornerRadius: cover.layer.cornerRadius)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        carried == nil && !places().isEmpty
    }

    /// The list does not scroll and the sheet does not close under a finger that took the cover.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        other is UIPanGestureRecognizer
    }

    @objc private func panned() {
        let point = pan.location(in: stage)
        switch pan.state {
        case .began:
            pickUp()
            grip = CGPoint(x: (carried?.center.x ?? point.x) - point.x, y: (carried?.center.y ?? point.y) - point.y)
            places().forEach { $0.isOpen = true }
            over.prepare()
            carry(to: point)
        case .changed:
            carry(to: point)
        case .ended:
            letGo(at: point, velocity: pan.velocity(in: stage))
        default:
            putBack(velocity: .zero)
        }
    }

    /// Sends the cover to `tile` by itself, for a tile that was tapped.
    func fly(to tile: PlayOnPlaceTile) {
        guard carried == nil else { return }
        pickUp()
        land(on: tile, velocity: .zero)
    }

    private func pickUp() {
        let picture = UIImageView(image: cover.image)
        picture.contentMode = cover.contentMode
        picture.backgroundColor = .flaccyTertiaryFill
        picture.tintColor = cover.tintColor
        picture.preferredSymbolConfiguration = cover.preferredSymbolConfiguration
        picture.clipsToBounds = true
        picture.layer.cornerRadius = cover.layer.cornerRadius
        picture.layer.cornerCurve = .continuous
        let holder = UIView(frame: cover.convert(cover.bounds, to: stage))
        holder.isUserInteractionEnabled = false
        picture.frame = holder.bounds
        holder.addSubview(picture)
        holder.layer.shadowColor = UIColor.black.cgColor
        holder.layer.shadowOpacity = 0.35
        holder.layer.shadowRadius = 18
        holder.layer.shadowOffset = CGSize(width: 0, height: 10)
        holder.layer.shadowPath = UIBezierPath(roundedRect: holder.bounds, cornerRadius: cover.layer.cornerRadius).cgPath
        stage.addSubview(holder)
        carried = holder
        cover.alpha = 0.18
        lift.impactOccurred()
    }

    private func carry(to point: CGPoint) {
        guard let carried else { return }
        carried.center = CGPoint(x: point.x + grip.x, y: point.y + grip.y)
        let lean = UIAccessibility.isReduceMotionEnabled ? 0 : min(max(pan.velocity(in: stage).x / 6_000, -0.16), 0.16)
        let tiles = places()
        let under = tiles.first { frame(of: $0).contains(point) }
        if let under, !under.isLit {
            over.selectionChanged()
            over.prepare()
        }
        tiles.forEach { $0.isLit = $0 === under }
        let scale: CGFloat = under == nil ? 1.05 : 0.62
        UIView.animate(withDuration: 0.2, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState, .curveEaseOut]) {
            carried.transform = CGAffineTransform(rotationAngle: lean).scaledBy(x: scale, y: scale)
        }
    }

    private func letGo(at point: CGPoint, velocity: CGPoint) {
        let tiles = places()
        guard let landing = PlayOn.Throw.landing(from: point, velocity: velocity, on: tiles.map(frame(of:))) else {
            return putBack(velocity: velocity)
        }
        land(on: tiles[landing], velocity: velocity)
    }

    private func land(on tile: PlayOnPlaceTile, velocity: CGPoint) {
        close(but: tile)
        onLand(tile)
        let end = tile.heart(in: stage)
        move(to: end, velocity: velocity, scale: Self.landedScale, damping: 0.86, duration: 0.42) { [weak self, weak tile] in
            tile?.isLit = false
            tile?.takeTheHit()
            self?.dropCarried(alongside: 0.16)
        }
    }

    private func putBack(velocity: CGPoint) {
        close(but: nil)
        let home = cover.convert(CGPoint(x: cover.bounds.midX, y: cover.bounds.midY), to: stage)
        move(to: home, velocity: velocity, scale: 1, damping: 0.74, duration: 0.5) { [weak self] in self?.dropCarried(alongside: 0) }
    }

    private func close(but kept: PlayOnPlaceTile?) {
        for tile in places() {
            tile.isOpen = false
            tile.isLit = tile === kept
        }
    }

    private func dropCarried(alongside duration: TimeInterval) {
        let gone = carried
        carried = nil
        UIView.animate(withDuration: duration, delay: 0, options: .allowUserInteraction) {
            self.cover.alpha = 1
            gone?.alpha = 0
        } completion: { _ in
            gone?.removeFromSuperview()
        }
    }

    /// Carries the cover on from where the finger left it at the speed it had; with Reduce Motion it fades away instead.
    private func move(
        to end: CGPoint, velocity: CGPoint, scale: CGFloat, damping: CGFloat, duration: TimeInterval, then arrived: @escaping () -> Void
    ) {
        guard let carried else { return arrived() }
        guard !UIAccessibility.isReduceMotionEnabled else { return arrived() }
        let way = CGPoint(x: end.x - carried.center.x, y: end.y - carried.center.y)
        let spring = UISpringTimingParameters(dampingRatio: damping, initialVelocity: CGVector(
            dx: abs(way.x) > 1 ? velocity.x / way.x : 0, dy: abs(way.y) > 1 ? velocity.y / way.y : 0
        ))
        let animator = UIViewPropertyAnimator(duration: duration, timingParameters: spring)
        animator.addAnimations {
            carried.center = end
            carried.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
        animator.addCompletion { _ in arrived() }
        animator.startAnimation()
    }

    private func frame(of tile: PlayOnPlaceTile) -> CGRect {
        tile.superview?.convert(CGRect(
            x: tile.center.x - tile.bounds.width / 2, y: tile.center.y - tile.bounds.height / 2,
            width: tile.bounds.width, height: tile.bounds.height
        ), to: stage) ?? .null
    }
}
