import UIKit

/// Where the song is. Under the focus the bar grows and takes the remote: a press to either side jumps ten seconds, holding it
/// goes on jumping, and a finger moved along the touch surface looks for a place, which select or a moment's rest then plays.
final class TVScrubberView: UIView {

    /// How far one press to a side jumps.
    static let step: TimeInterval = 10
    /// How much of the song a finger crosses from one side of the touch surface to the other.
    private static let share: CGFloat = 0.35
    private static let settles: Duration = .milliseconds(900)

    var onSeek: ((TimeInterval) -> Void)?
    /// Told when a look for a place begins and ends.
    var onScrubbing: ((Bool) -> Void)?

    private let track = UIView()
    private let fill = UIView()
    private let knob = UIView()
    private let elapsed = UILabel.tv(font: TVFont.clock, color: TVColor.secondInk, alignment: .left)
    private let remaining = UILabel.tv(font: TVFont.clock, color: TVColor.secondInk, alignment: .right)
    private var trackHeight: NSLayoutConstraint?
    private var time: TimeInterval = 0
    private var duration: TimeInterval = 0
    private var looked: TimeInterval?
    private var lookedFrom: TimeInterval = 0
    private var settling: Task<Void, Never>?
    private var repeating: Task<Void, Never>?
    private var held: Set<UIPress.PressType> = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        semanticContentAttribute = .playback
        for view in [track, fill, knob] { view.isUserInteractionEnabled = false }
        track.backgroundColor = UIColor(white: 1, alpha: 0.24)
        fill.backgroundColor = UIColor(white: 1, alpha: 0.75)
        knob.backgroundColor = .white
        knob.layer.shadowColor = UIColor.black.cgColor
        knob.layer.shadowOpacity = 0.5
        knob.layer.shadowRadius = 8
        knob.layer.shadowOffset = .zero
        knob.alpha = 0
        track.clipsToBounds = true
        track.addSubview(fill)
        for label in [elapsed, remaining] { label.semanticContentAttribute = .playback }
        add(track, elapsed, remaining)
        addSubview(knob)
        let height = track.heightAnchor.constraint(equalToConstant: 8)
        trackHeight = height
        NSLayoutConstraint.activate([
            height,
            track.leftAnchor.constraint(equalTo: leftAnchor),
            track.rightAnchor.constraint(equalTo: rightAnchor),
            track.centerYAnchor.constraint(equalTo: topAnchor, constant: 20),
            elapsed.leftAnchor.constraint(equalTo: leftAnchor),
            elapsed.topAnchor.constraint(equalTo: topAnchor, constant: 42),
            elapsed.bottomAnchor.constraint(equalTo: bottomAnchor),
            remaining.rightAnchor.constraint(equalTo: rightAnchor),
            remaining.topAnchor.constraint(equalTo: elapsed.topAnchor),
        ])
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        addGestureRecognizer(pan)
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Playback position")
        accessibilityTraits = .adjustable
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var canBecomeFocused: Bool { duration > 0 }

    var isScrubbing: Bool { looked != nil }

    func show(time: TimeInterval, duration: TimeInterval) {
        self.time = time
        self.duration = duration
        render()
    }

    private func render() {
        let shown = looked ?? time
        elapsed.text = Self.clock(shown)
        remaining.text = duration > 0 ? "-\(Self.clock(max(duration - shown, 0)))" : ""
        let share = duration > 0 ? CGFloat(min(max(shown / duration, 0), 1)) : 0
        fill.frame = CGRect(x: 0, y: 0, width: track.bounds.width * share, height: track.bounds.height)
        let side: CGFloat = 30
        knob.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        knob.layer.cornerRadius = side / 2
        knob.center = CGPoint(x: track.frame.minX + track.bounds.width * share, y: track.frame.midY)
        accessibilityValue = "\(Self.clock(shown)) / \(Self.clock(duration))"
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let whole = Duration.seconds(max(seconds, 0).rounded(.down))
        return whole.formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        track.layer.cornerRadius = track.bounds.height / 2
        render()
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        if !isFocused { letGo() }
        coordinator.addCoordinatedAnimations { self.repaint() }
    }

    private func repaint() {
        trackHeight?.constant = isFocused ? 16 : 8
        fill.backgroundColor = UIColor(white: 1, alpha: isFocused ? 1 : 0.75)
        knob.alpha = isFocused ? 1 : 0
        elapsed.textColor = isFocused ? TVColor.ink : TVColor.secondInk
        remaining.textColor = elapsed.textColor
        layoutIfNeeded()
        render()
    }

    /// While it has the focus, moving to a side is looking for a place, not leaving.
    override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
        guard isFocused else { return super.shouldUpdateFocus(in: context) }
        return context.focusHeading != .left && context.focusHeading != .right && !(isScrubbing && settling == nil)
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        for press in presses {
            switch press.type {
            case .leftArrow, .rightArrow: jump(press.type)
            case .select where isScrubbing: settle()
            case .select: TVPlayPause.press()
            case .menu where isScrubbing: giveUp()
            default: super.pressesBegan([press], with: event)
            }
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        presses.forEach { held.remove($0.type) }
        if held.isEmpty { repeating?.cancel() }
        super.pressesEnded(presses, with: event)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        presses.forEach { held.remove($0.type) }
        if held.isEmpty { repeating?.cancel() }
        super.pressesCancelled(presses, with: event)
    }

    private func jump(_ side: UIPress.PressType) {
        let step = side == .rightArrow ? Self.step : -Self.step
        held.insert(side)
        look(at: (looked ?? time) + step)
        settleSoon()
        repeating?.cancel()
        repeating = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            while !Task.isCancelled {
                guard let self, self.held.contains(side), self.isFocused else { return }
                self.look(at: (self.looked ?? self.time) + step)
                self.settleSoon()
                try? await Task.sleep(for: .milliseconds(140))
            }
        }
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        guard isFocused, duration > 0 else { return }
        let moved = pan.translation(in: self)
        switch pan.state {
        case .began:
            lookedFrom = looked ?? time
        case .changed:
            guard isScrubbing || abs(moved.x) > 60, abs(moved.x) > abs(moved.y) else { return }
            settling?.cancel()
            settling = nil
            look(at: lookedFrom + Double(moved.x / max(bounds.width, 1) * Self.share) * duration)
        case .ended, .cancelled, .failed:
            if isScrubbing { settleSoon() }
        default: break
        }
    }

    private func look(at place: TimeInterval) {
        guard duration > 0 else { return }
        if looked == nil { onScrubbing?(true) }
        looked = min(max(place, 0), max(duration - 1, 0))
        render()
    }

    private func settleSoon() {
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: Self.settles)
            guard !Task.isCancelled else { return }
            self?.settle()
        }
    }

    /// Plays from the place that was found.
    private func settle() {
        settling?.cancel()
        settling = nil
        guard let place = looked else { return }
        time = place
        looked = nil
        onSeek?(place)
        onScrubbing?(false)
        render()
    }

    /// Back stays where the song is, whatever was being looked for.
    private func giveUp() {
        settling?.cancel()
        settling = nil
        letGo()
    }

    /// Forgets the place that was being looked for. A jump by a press is kept even when the focus moves on at once.
    private func letGo() {
        repeating?.cancel()
        held.removeAll()
        guard isScrubbing else { return }
        if settling != nil { return settle() }
        looked = nil
        onScrubbing?(false)
        render()
    }

    override func accessibilityIncrement() {
        onSeek?(min(time + Self.step, max(duration - 1, 0)))
    }

    override func accessibilityDecrement() {
        onSeek?(max(time - Self.step, 0))
    }
}
