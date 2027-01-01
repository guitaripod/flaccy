import FlaccyResonance
import MidgarCore
import UIKit

/// Capsule scrubber built on a real UISlider so touch tracking is fully
/// native — vertical finger drift never cancels a scrub and the sheet's
/// dismiss pan defers to it. Touching anywhere on the track grabs that
/// position, the capsule grows while tracking, and selection haptics tick
/// at the quarter detents.
final class ScrubberView: UISlider {

    var onScrubBegan: (() -> Void)?
    var onScrubChanged: ((TimeInterval) -> Void)?
    var onScrubEnded: ((TimeInterval) -> Void)?
    var onAccessibilityAdjust: ((TimeInterval) -> Void)?

    /// Drawn as a thin string with a bead where the song is, which is how the player's water draws it, and as a capsule only
    /// under a finger.
    var isString = false {
        didSet { if isString != oldValue { updateAvailability() } }
    }

    private(set) var isScrubbing = false
    private(set) var duration: TimeInterval = 0
    private var isAbortingScrub = false
    private var isAwaitingDuration = false
    private var latchedFraction: Float = 0
    private var lastDetentZone = 0
    private let detentGenerator = UISelectionFeedbackGenerator()
    private let grabGenerator = UIImpactFeedbackGenerator(style: .light)

    private static let restingHeight: CGFloat = 7
    private static let trackingHeight: CGFloat = 14
    private static let unavailableHeight: CGFloat = 4
    /// The line, drawn here and not by the slider, which lets its own slide on with the speed of the finger that left it.
    private let line = UIView()
    private let played = UIView()
    /// Where the song is on the string.
    private let bead = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        minimumValue = 0
        maximumValue = 1
        setupLine()
        addTarget(self, action: #selector(valueDidChange), for: .valueChanged)
        accessibilityLabel = String(localized: "Playback position")
        semanticContentAttribute = .playback
        updateAvailability()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func setupLine() {
        minimumTrackTintColor = .clear
        maximumTrackTintColor = .clear
        for state in [UIControl.State.normal, .highlighted] { setThumbImage(UIImage(), for: state) }
        line.clipsToBounds = true
        line.addSubview(played)
        played.layer.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        bead.bounds.size = CGSize(width: ResonanceLine.bead * 2, height: ResonanceLine.bead * 2)
        bead.layer.cornerRadius = ResonanceLine.bead
        bead.backgroundColor = .white
        for part in [line, bead] {
            part.isUserInteractionEnabled = false
            addSubview(part)
        }
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: 44)
    }

    override var value: Float {
        didSet { layLine() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layLine()
    }

    private func layLine() {
        line.frame = lineFrame
        line.layer.cornerRadius = thickness / 2
        played.frame = CGRect(x: 0, y: 0, width: playheadX, height: thickness)
        played.layer.cornerRadius = min(playheadX, thickness) / 2
        bead.center = CGPoint(x: playheadX, y: lineFrame.midY)
    }

    /// Where the line lies, its edges on whole pixels.
    var lineFrame: CGRect {
        let scale = traitCollection.displayScale, top = ((bounds.height - thickness) / 2 * scale).rounded(.down) / scale
        return CGRect(x: 0, y: top, width: bounds.width, height: thickness)
    }

    private var thickness: CGFloat {
        if isScrubbing { return Self.trackingHeight }
        if isString { return ResonanceLine.width }
        return duration > 0 ? Self.restingHeight : Self.unavailableHeight
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: 0, dy: -8).contains(point)
    }

    var currentTime: TimeInterval {
        TimeInterval(value) * duration
    }

    /// Where the song is along the line; the string's runs between the middles of its round ends.
    var playheadX: CGFloat {
        let end = isString ? ResonanceLine.width / 2 : 0
        return end + (bounds.width - end * 2) * CGFloat(value)
    }

    func setProgress(currentTime: TimeInterval, duration: TimeInterval) {
        let resolved = duration.isFinite ? max(duration, 0) : 0
        let availabilityChanged = (self.duration > 0) != (resolved > 0)
        self.duration = resolved
        if availabilityChanged {
            updateAvailability()
        }
        if isScrubbing {
            if isAwaitingDuration, resolved > 0 {
                activateAwaitingScrub()
            }
            return
        }
        value = resolved > 0 ? Float(min(max(currentTime / resolved, 0), 1)) : 0
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        beginScrub(atFraction: grabbedValue(for: touch))
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        updateScrub(toFraction: grabbedValue(for: touch))
        return true
    }

    @discardableResult
    private func beginScrub(atFraction fraction: Float) -> Bool {
        if isScrubbing {
            MidgarLog.notice("scrub beginTracking while already scrubbing — recovering stale scrub", category: .ui)
            finishScrub()
        }
        isScrubbing = true
        latchedFraction = min(max(fraction, 0), 1)
        value = latchedFraction
        lastDetentZone = detentZone(for: value)
        isAwaitingDuration = duration <= 0
        animateTrackHeight()
        grabGenerator.impactOccurred()
        if isAwaitingDuration {
            MidgarLog.notice("scrub latched until duration resolves", category: .ui)
            return true
        }
        MidgarLog.debug("scrub beginTracking", category: .ui)
        detentGenerator.prepare()
        onScrubBegan?()
        onScrubChanged?(currentTime)
        return true
    }

    private func updateScrub(toFraction fraction: Float) {
        latchedFraction = min(max(fraction, 0), 1)
        value = latchedFraction
        if isAwaitingDuration {
            if duration > 0 {
                activateAwaitingScrub()
            }
            return
        }
        tickDetentIfCrossed()
        onScrubChanged?(currentTime)
    }

    private func activateAwaitingScrub() {
        isAwaitingDuration = false
        value = latchedFraction
        lastDetentZone = detentZone(for: value)
        MidgarLog.debug("scrub active once duration resolved", category: .ui)
        detentGenerator.prepare()
        onScrubBegan?()
        onScrubChanged?(currentTime)
    }

    private func updateAvailability() {
        let available = duration > 0
        paint()
        var traits: UIAccessibilityTraits = .adjustable
        if !available {
            traits.insert(.notEnabled)
        }
        accessibilityTraits = traits
        setNeedsLayout()
        setNeedsDisplay()
    }

    private func paint() {
        let available = duration > 0
        line.backgroundColor = .white.withAlphaComponent(available ? (isString ? ResonanceLine.ahead : 0.25) : 0.07)
        played.backgroundColor = .white.withAlphaComponent(available ? 1 : 0.12)
        bead.alpha = isString && available && !isScrubbing ? 1 : 0
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        MidgarLog.debug("scrub endTracking", category: .ui)
        finishScrub()
    }

    override func cancelTracking(with event: UIEvent?) {
        MidgarLog.debug("scrub cancelTracking", category: .ui)
        finishScrub()
    }

    /// UIControl's endTracking is not guaranteed to arrive — an ancestor
    /// gesture recognizer can swallow the touch-up — so the raw touch events
    /// are a second line of defense that ends the scrub no matter what the
    /// control-tracking machinery saw.
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        if isScrubbing {
            MidgarLog.notice("scrub finished via touchesEnded fallback", category: .ui)
            finishScrub()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        if isScrubbing {
            MidgarLog.notice("scrub finished via touchesCancelled fallback", category: .ui)
            finishScrub()
        }
    }

    override func accessibilityIncrement() {
        guard duration > 0 else { return }
        onAccessibilityAdjust?(min(currentTime + 15, duration))
    }

    override func accessibilityDecrement() {
        guard duration > 0 else { return }
        onAccessibilityAdjust?(max(currentTime - 15, 0))
    }

    #if DEBUG
    func exerciseBeginScrub(atFraction fraction: Float) {
        _ = beginScrub(atFraction: fraction)
    }

    func exerciseMoveScrub(toFraction fraction: Float) {
        updateScrub(toFraction: fraction)
    }

    func exerciseEndScrub() {
        finishScrub()
    }
    #endif

    @objc private func valueDidChange() {
        MidgarLog.debug("scrub valueChanged native value=\(value) isScrubbing=\(isScrubbing)", category: .ui)
        guard isScrubbing else { return }
        onScrubChanged?(currentTime)
    }

    private func grabbedValue(for touch: UITouch) -> Float {
        let width = max(bounds.width, 1)
        return Float(min(max(touch.location(in: self).x / width, 0), 1))
    }

    /// Ends an in-flight scrub without emitting `onScrubEnded`, for when the
    /// track changes underneath the gesture and seeking to the grabbed
    /// position would land on the wrong song.
    func abortScrub() {
        guard isScrubbing else { return }
        MidgarLog.debug("scrub aborted (track changed)", category: .ui)
        isAbortingScrub = true
        cancelTracking(with: nil)
        isAbortingScrub = false
    }

    private func finishScrub() {
        guard isScrubbing else { return }
        isScrubbing = false
        let awaitingDuration = isAwaitingDuration
        isAwaitingDuration = false
        animateTrackHeight()
        guard !isAbortingScrub else { return }
        guard !awaitingDuration, duration > 0 else {
            MidgarLog.notice("scrub ended before duration resolved", category: .ui)
            return
        }
        onScrubEnded?(currentTime)
    }

    private func animateTrackHeight() {
        paint()
        let update = { self.setNeedsLayout(); self.layoutIfNeeded() }
        if UIAccessibility.isReduceMotionEnabled {
            update()
        } else {
            UIViewPropertyAnimator(duration: 0.24, dampingRatio: 0.8, animations: update).startAnimation()
        }
    }

    private func detentZone(for value: Float) -> Int {
        min(Int(value * 4), 3)
    }

    private func tickDetentIfCrossed() {
        let zone = detentZone(for: value)
        guard zone != lastDetentZone else { return }
        lastDetentZone = zone
        detentGenerator.selectionChanged()
        detentGenerator.prepare()
    }
}
