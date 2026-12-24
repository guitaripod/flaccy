import FlaccyCore
import UIKit

/// A volume bar worked like a real fader: it swells under the finger, follows it from wherever it came down, says the level
/// in numbers inside the bar, clicks every five percent a little harder the louder it gets, and stretches against the wall
/// at either end before springing back. It draws only while something moves.
///
/// Silence is on the left in every language, as the scrubber's beginning is.
final class VolumeBar: UIControl {

    struct Look {
        var fill: UIColor
        var track: UIColor
        var glow: UIColor
        /// The number's colour on the fill, and past its end on the track.
        var numberOnFill: UIColor
        var numberOnTrack: UIColor
    }

    /// Called with every level a person sets, from a finger or from VoiceOver.
    var onSet: ((Double) -> Void)?
    /// Called as the drawn level moves, for what is drawn beside the bar.
    var onShow: ((Double) -> Void)?

    private(set) var level: Double = 0
    var look: Look { didSet { applyLook() } }

    private static let restingHeight: CGFloat = 8
    private static let hoverHeight: CGFloat = 12
    private static let heldHeight: CGFloat = 28
    private static let accessibilityStep = 0.05

    private let glow = UIView()
    private let track = UIView()
    private let fill = UIView()
    private let number = UILabel()

    private var shown = VolumeSpring(at: 0, stiffness: 260, damping: 30)
    private var height = VolumeSpring(at: VolumeBar.restingHeight, stiffness: 460, damping: 25)
    private var stretch = VolumeSpring(at: 0, stiffness: 520, damping: 20)
    private var numberSide = VolumeSpring(at: 1, stiffness: 420, damping: 36)
    private var drag: VolumeDrag?
    private var notches = VolumeNotches(at: 0)
    private var numberShown = -1
    private var isHovered = false
    private var displayLink: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0

    private let grab = UIImpactFeedbackGenerator(style: .soft)
    private let click = UIImpactFeedbackGenerator(style: .light)
    private let wall = UIImpactFeedbackGenerator(style: .rigid)

    init(look: Look) {
        self.look = look
        super.init(frame: .zero)
        semanticContentAttribute = .playback
        for view in [glow, track] {
            view.isUserInteractionEnabled = false
            addSubview(view)
        }
        track.clipsToBounds = true
        track.addSubview(fill)
        track.addSubview(number)
        glow.layer.shadowOffset = .zero
        number.font = .monospacedDigitSystemFont(ofSize: 14, weight: .bold)
        number.textAlignment = .center
        number.alpha = 0
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
        accessibilityLabel = String(localized: "Volume")
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered)))
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (bar: VolumeBar, _) in bar.applyLook() }
        applyLook()
        showLevel()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: 44)
    }

    override var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            if !isEnabled { cancelTracking(with: nil) }
            accessibilityTraits = isEnabled ? .adjustable : [.adjustable, .notEnabled]
            let alpha: CGFloat = isEnabled ? 1 : 0.35
            UIView.animate(withDuration: 0.25) { self.alpha = alpha }
        }
    }

    /// Shows a level that was set somewhere else. A finger on the bar outranks it.
    func show(_ level: Double, animated: Bool) {
        guard drag == nil else { return }
        let level = min(max(level, 0), 1)
        guard abs(level - self.level) > 0.0005 || !animated else { return }
        self.level = level
        showLevel()
        if animated, window != nil {
            shown.target = level
            run()
        } else {
            shown.place(at: level)
            numberSide.place(at: fitsInside(level: level) ? 1 : 0)
            setNeedsLayout()
        }
    }

    /// Sets a level as a person does, away from the finger: from VoiceOver or a press on the glyph beside the bar.
    func set(_ level: Double) {
        guard isEnabled else { return }
        show(level, animated: true)
        onSet?(self.level)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { settleAtOnce() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        draw()
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        applyLook()
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -4, dy: -6).contains(point)
    }

    /// Keeps the pans above the bar, the player's and a sheet's, from taking the finger that works it.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer.view === self || !isTracking
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        beginDrag(at: touch.location(in: self).x)
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        drag(to: touch.preciseLocation(in: self).x)
        return true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        super.endTracking(touch, with: event)
        endDrag()
    }

    override func cancelTracking(with event: UIEvent?) {
        super.cancelTracking(with: event)
        endDrag()
    }

    func beginDrag(at x: CGFloat) {
        drag = VolumeDrag(startLevel: level, startX: x, width: bounds.width)
        notches = VolumeNotches(at: level)
        shown.target = level
        height.target = Self.heldHeight
        grab.impactOccurred(intensity: 0.7)
        click.prepare()
        run()
    }

    func drag(to x: CGFloat) {
        guard let drag else { return }
        let level = drag.level(at: x)
        if !UIAccessibility.isReduceMotionEnabled { stretch.place(at: drag.stretch(at: x)) }
        feel(notches.arrive(at: level))
        if level != self.level {
            self.level = level
            shown.place(at: level)
            showLevel()
            onSet?(level)
        }
        run()
    }

    func endDrag() {
        guard drag != nil else { return }
        drag = nil
        height.target = isHovered ? Self.hoverHeight : Self.restingHeight
        stretch.target = 0
        run()
    }

    private func feel(_ feel: VolumeNotches.Feel?) {
        switch feel {
        case .notch: click.impactOccurred(intensity: 0.35 + 0.5 * level)
        case .silence: wall.impactOccurred(intensity: 0.6)
        case .full: wall.impactOccurred(intensity: 1)
        case nil: return
        }
        click.prepare()
    }

    @objc private func hovered(_ hover: UIHoverGestureRecognizer) {
        isHovered = hover.state == .began || hover.state == .changed
        guard drag == nil else { return }
        height.target = isHovered ? Self.hoverHeight : Self.restingHeight
        run()
    }

    private func applyLook() {
        track.backgroundColor = look.track
        fill.backgroundColor = look.fill
        glow.layer.shadowColor = look.glow.resolvedColor(with: traitCollection).cgColor
        setNeedsLayout()
    }

    private func showLevel() {
        let percent = Int((level * 100).rounded())
        guard percent != numberShown else { return }
        numberShown = percent
        number.text = (Double(percent) / 100).formatted(.percent.precision(.fractionLength(0)))
        number.sizeToFit()
        accessibilityValue = number.text
    }

    private func fitsInside(level: Double) -> Bool {
        CGFloat(level) * bounds.width > number.bounds.width + 20
    }

    private func draw() {
        let give = abs(stretch.value)
        let thickness = max(height.value, 1) * (1 - give / 70)
        let frame = CGRect(
            x: min(stretch.value, 0), y: (bounds.height - thickness) / 2, width: bounds.width + give, height: thickness
        )
        let end = min(max(shown.value, 0), 1) * frame.width
        let held = min(max((height.value - Self.hoverHeight) / (Self.heldHeight - Self.hoverHeight), 0), 1)
        track.frame = frame
        track.layer.cornerRadius = thickness / 2
        fill.frame = CGRect(x: -thickness, y: 0, width: end + thickness, height: thickness)
        fill.layer.cornerRadius = min(thickness / 2, 8)
        drawNumber(end: end, thickness: thickness, held: held)
        drawGlow(around: CGRect(x: frame.minX, y: frame.minY, width: end, height: thickness), held: held)
    }

    /// The number rides just inside the end of the fill, and steps out onto the track where the fill is too short for it.
    private func drawNumber(end: CGFloat, thickness: CGFloat, held: CGFloat) {
        let half = number.bounds.width / 2
        let inside = end - half - 11
        let outside = end + half + 9
        let side = min(max(numberSide.value, 0), 1)
        number.center = CGPoint(x: outside + (inside - outside) * side, y: thickness / 2)
        number.alpha = held * held * abs(side * 2 - 1)
        number.textColor = side > 0.5 ? look.numberOnFill : look.numberOnTrack
    }

    private func drawGlow(around fill: CGRect, held: CGFloat) {
        let strength = held * (0.25 + 0.6 * min(max(shown.value, 0), 1))
        glow.layer.shadowOpacity = Float(strength)
        guard strength > 0 else { return }
        glow.layer.shadowRadius = 8 + 8 * shown.value
        glow.layer.shadowPath = UIBezierPath(roundedRect: fill, cornerRadius: min(fill.height, fill.width) / 2).cgPath
    }

    /// Runs on every refresh the display has while anything moves, and stops by itself.
    private func run() {
        guard window != nil else { return settleAtOnce() }
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(frameArrived))
        let refresh = Float((window?.screen ?? .main).maximumFramesPerSecond)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: refresh, maximum: refresh, preferred: refresh)
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastFrame = CACurrentMediaTime()
    }

    @objc private func frameArrived(_ link: CADisplayLink) {
        let time = link.targetTimestamp - lastFrame
        lastFrame = link.targetTimestamp
        numberSide.target = fitsInside(level: level) ? 1 : 0
        calmIfAsked()
        shown.advance(by: time)
        height.advance(by: time)
        numberSide.advance(by: time)
        if drag == nil { stretch.advance(by: time) }
        draw()
        onShow?(Double(min(max(shown.value, 0), 1)))
        let settled = [
            shown.settles(within: 0.0005), height.settles(within: 0.05), numberSide.settles(within: 0.005),
            drag != nil || stretch.settles(within: 0.05),
        ]
        if !settled.contains(false) {
            draw()
            stop()
        }
    }

    /// With Reduce Motion the bar still grows under the finger, without the bounce.
    private func calmIfAsked() {
        height.damping = UIAccessibility.isReduceMotionEnabled ? 46 : 25
    }

    private func settleAtOnce() {
        stop()
        drag = nil
        shown.place(at: level)
        height.place(at: Self.restingHeight)
        stretch.place(at: 0)
        numberSide.place(at: fitsInside(level: level) ? 1 : 0)
        setNeedsLayout()
    }

    private func stop() {
        displayLink?.invalidate()
        displayLink = nil
    }

    override func accessibilityIncrement() { set(level + Self.accessibilityStep) }

    override func accessibilityDecrement() { set(level - Self.accessibilityStep) }
}
