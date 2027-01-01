import UIKit

/// The player as its lyrics and its queue reach it: what their own scrolling tells it.
@MainActor
protocol PlayerPageHost: AnyObject {
    func pageDidScroll(_ scroll: UIScrollView)
    func pageWillEndDragging(_ scroll: UIScrollView, target: inout CGPoint)
    func pageDidEndDragging(_ scroll: UIScrollView)
}

/// Lyrics or the queue as the player keeps them: made once, laid out before they are asked for, asleep while they are
/// out of sight, and told how much of their foot the controls stand over.
@MainActor
protocol PlayerPage: UIViewController {

    var host: PlayerPageHost? { get set }

    /// The scrolling the page does, whichever of its views does it now.
    var pageScrolls: [UIScrollView] { get }

    /// Wakes the page as it comes into sight, or puts it to sleep.
    func setShown(_ shown: Bool)

    /// `rest` is how much of the page's foot the controls cover where they usually stand, which places its content;
    /// `showing` is how much they cover now, which only fades it, so nothing moves under the reader as they come and go.
    func setFoot(rest: CGFloat, showing: CGFloat)
}

/// Tells the player that a finger is on it, without taking part in what the finger does.
final class TouchWatcher: UIGestureRecognizer {

    var onTouch: ((Bool) -> Void)?
    /// Told where a finger lands, and with `false` where it has been drawn to since.
    var onFinger: ((CGPoint, Bool) -> Void)?
    private(set) var isTouching = false

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { onFinger?(touch.location(in: view), true) }
        guard !isTouching else { return }
        isTouching = true
        onTouch?(true)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { onFinger?(touch.location(in: view), false) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        endIfLifted(event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        endIfLifted(event)
    }

    override func reset() {
        super.reset()
        lift()
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    private func endIfLifted(_ event: UIEvent) {
        let down = event.allTouches?.contains { $0.phase != .ended && $0.phase != .cancelled } ?? false
        guard !down else { return }
        lift()
        state = .failed
    }

    private func lift() {
        guard isTouching else { return }
        isTouching = false
        onTouch?(false)
    }
}

/// The cover on its way between its place in the middle of the player and the compact header, drawn by a picture of its
/// own so neither place has to stretch.
final class CoverFlightView: UIImageView {

    private var middle = CGRect.zero
    private var header = CGRect.zero

    init() {
        super.init(frame: .zero)
        clipsToBounds = true
        isHidden = true
        isUserInteractionEnabled = false
        layer.cornerCurve = .continuous
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Takes over from `cover`, to fly between two places in the player.
    func takeOff(as cover: UIImageView, middle: CGRect, header: CGRect) {
        self.middle = middle
        self.header = header
        wear(cover)
        isHidden = false
    }

    func wear(_ cover: UIImageView) {
        contentMode = cover.contentMode
        image = cover.image
        backgroundColor = cover.backgroundColor
        tintColor = cover.tintColor
        preferredSymbolConfiguration = cover.preferredSymbolConfiguration
    }

    func land() {
        isHidden = true
        image = nil
    }

    /// `share` is 0 in the middle of the player and 1 in the header.
    func fly(_ share: CGFloat, middleRadius: CGFloat, headerRadius: CGFloat) {
        frame = PlayerPageMotion.between(middle, header, share)
        layer.cornerRadius = middleRadius + (headerRadius - middleRadius) * share
    }
}

/// What a page shows through: solid in the middle, fading at its top and at its foot. The fades are views, so the foot
/// can rise and fall with the controls in the same animation that moves them.
final class PageEdgeMask: UIView {

    private let top = UIImageView()
    private let middle = UIView()
    private let foot = UIImageView()
    private let plain = UIView()
    private let plainTop = UIImageView()
    private let plainRest = UIView()
    static let topFade: CGFloat = 24
    static let footFade: CGFloat = 36

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        middle.backgroundColor = .black
        top.image = Self.fade(up: true)
        foot.image = Self.fade(up: false)
        plainTop.image = Self.fade(up: true)
        plainRest.backgroundColor = .black
        plain.alpha = 0
        for part in [plainTop, plainRest] { plain.addSubview(part) }
        for part in [top, plain, middle, foot] { addSubview(part) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The picture of the page's top, where something in its corner asks for more than a plain fade.
    func setTop(_ picture: UIImage?) {
        top.image = picture ?? Self.fade(up: true)
    }

    /// Shows what the top's own picture leaves out, by `share`, while nothing stands in the corner.
    func openCorner(_ share: CGFloat) {
        plain.alpha = share
    }

    /// Fits the mask to a page whose foot is covered for `covered` points, with a top strip `strip` points tall.
    func fit(_ size: CGSize, strip: CGFloat = topFade, covered: CGFloat) {
        guard size.width > 1, size.height > 1 else { return }
        frame = CGRect(origin: .zero, size: size)
        let floor = max(size.height - max(covered, 0), 1)
        let head = min(strip, floor)
        let tail = min(Self.footFade, floor - head)
        top.frame = CGRect(x: 0, y: 0, width: size.width, height: head)
        plain.frame = top.frame
        let fade = min(Self.topFade, head)
        plainTop.frame = CGRect(x: 0, y: 0, width: size.width, height: fade)
        plainRest.frame = CGRect(x: 0, y: fade, width: size.width, height: head - fade)
        middle.frame = CGRect(x: 0, y: head, width: size.width, height: max(floor - tail - head, 0))
        foot.frame = CGRect(x: 0, y: floor - tail, width: size.width, height: tail)
    }

    /// An eased fade one point wide, stretched to whatever it is given.
    private static func fade(up: Bool) -> UIImage {
        let size = CGSize(width: 1, height: 32)
        return UIGraphicsImageRenderer(size: size).image { context in
            for row in 0..<32 {
                let share = (CGFloat(row) + 0.5) / 32
                let eased = share * share * (3 - 2 * share)
                UIColor.black.withAlphaComponent(up ? eased : 1 - eased).setFill()
                context.fill(CGRect(x: 0, y: CGFloat(row), width: 1, height: 1))
            }
        }
    }
}
