import FlaccyCore
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Behind the Song under the player: a scroll view laid over the whole Now Playing screen whose content starts one
/// screen down, so at rest the player is untouched and a push upward anywhere on it brings the cards up over it. The
/// player is never moved or transformed (its layout reads the safe area), only dimmed beneath the cards; touches on the
/// empty first screen fall through to the player's own controls, and the scroll's pan lives on the player's view so
/// the same drag that starts on the cover carries on into the notes.
final class BehindTheSongView: UIScrollView {

    static let columnWidth: CGFloat = 640
    static let wideColumnWidth: CGFloat = 980

    /// Decides whether a drag that starts at a point of the player may scroll the notes: refused over sliders, inside
    /// the lyrics and queue panels, and for a pull downward at rest, which the player's own collapse takes.
    var allowsScroll: ((CGPoint, CGPoint) -> Bool)?
    var onReveal: ((CGFloat) -> Void)?
    /// A drag's spring has set the notes down on a rest.
    var onLand: ((BehindTheSongRest) -> Void)?

    let kicker = UILabel()
    let cardsStack = UIStackView()
    private let column = UIStackView()
    private let leftColumn = UIStackView()
    private let rightColumn = UIStackView()
    private let topSpacer = UIView()
    private var topSpacerHeight: NSLayoutConstraint!
    private var columnWidth: NSLayoutConstraint!
    private var bottomPadding: NSLayoutConstraint!
    private var bottomHug: NSLayoutConstraint!
    private var coverRoom: NSLayoutConstraint!
    private var cards: [UIView] = []
    private var isWide = false
    private var lastReveal: CGFloat = -1
    private var nudging = false
    private var snap: Snap?
    private var snapLink: CADisplayLink?
    private var stopsAtNotes = false
    private var caughtRest: BehindTheSongRest?
    private var lastScroll: (offset: CGFloat, time: CFTimeInterval)?

    /// A spring under way: where it goes, how it moves there, when it began, and whether it has reached the rest yet.
    private struct Snap {
        let rest: BehindTheSongRest
        let target: CGFloat
        let spring: BehindTheSongSpring
        let start: CFTimeInterval
        let announcesLanding: Bool
        var landed = false
    }

    /// The height of the band over the cards that the pinned bar covers once the notes are up: the cards stop under it.
    var barClearance: CGFloat = 0 {
        didSet { if barClearance != oldValue { setNeedsLayout() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        alwaysBounceVertical = false
        delaysContentTouches = false
        decelerationRate = .normal
        scrollsToTop = false
        accessibilityIdentifier = "nowplaying.behindTheSong"
        buildContent()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func buildContent() {
        topSpacer.translatesAutoresizingMaskIntoConstraints = false
        topSpacer.isUserInteractionEnabled = false
        addSubview(topSpacer)

        kicker.text = BehindTheSongCopy.sectionTitle.localizedUppercase
        kicker.font = .systemFont(ofSize: 13, weight: .bold)
        kicker.textColor = UIColor.white.withAlphaComponent(0.6)
        kicker.adjustsFontForContentSizeCategory = true
        kicker.accessibilityTraits = .header

        for stack in [leftColumn, rightColumn] {
            stack.axis = .vertical
            stack.spacing = 14
            stack.alignment = .fill
        }
        cardsStack.axis = .horizontal
        cardsStack.spacing = 14
        cardsStack.alignment = .top
        cardsStack.distribution = .fillEqually
        cardsStack.addArrangedSubview(leftColumn)

        column.axis = .vertical
        column.spacing = 12
        column.alignment = .fill
        column.addArrangedSubview(kicker)
        column.addArrangedSubview(cardsStack)
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)

        topSpacerHeight = topSpacer.heightAnchor.constraint(equalToConstant: 800)
        let fill = column.widthAnchor.constraint(equalTo: frameLayoutGuide.widthAnchor, constant: -32)
        fill.priority = .init(999)
        columnWidth = column.widthAnchor.constraint(lessThanOrEqualToConstant: Self.columnWidth)
        bottomPadding = contentLayoutGuide.bottomAnchor.constraint(greaterThanOrEqualTo: column.bottomAnchor, constant: 40)
        bottomHug = contentLayoutGuide.bottomAnchor.constraint(equalTo: column.bottomAnchor, constant: 40)
        bottomHug.priority = .init(200)
        coverRoom = contentLayoutGuide.heightAnchor.constraint(greaterThanOrEqualTo: frameLayoutGuide.heightAnchor, multiplier: 2)
        NSLayoutConstraint.activate([
            topSpacer.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor),
            topSpacer.leadingAnchor.constraint(equalTo: contentLayoutGuide.leadingAnchor),
            topSpacer.widthAnchor.constraint(equalTo: frameLayoutGuide.widthAnchor),
            topSpacerHeight,
            column.topAnchor.constraint(equalTo: topSpacer.bottomAnchor),
            column.centerXAnchor.constraint(equalTo: frameLayoutGuide.centerXAnchor),
            fill,
            columnWidth,
            bottomPadding,
            bottomHug,
            coverRoom,
            contentLayoutGuide.widthAnchor.constraint(equalTo: frameLayoutGuide.widthAnchor),
        ])
    }

    /// Lays the cards out in the given order: one column on a phone, two side by side once the window has the room,
    /// the left one taking every other card so the two stay about as tall.
    func setCards(_ views: [UIView]) {
        cards = views
        arrangeCards()
    }

    private func arrangeCards() {
        for stack in [leftColumn, rightColumn] {
            for view in stack.arrangedSubviews {
                stack.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
        }
        if isWide {
            if rightColumn.superview == nil { cardsStack.addArrangedSubview(rightColumn) }
            for (index, card) in cards.enumerated() {
                (index.isMultiple(of: 2) ? leftColumn : rightColumn).addArrangedSubview(card)
            }
        } else {
            rightColumn.removeFromSuperview()
            for card in cards { leftColumn.addArrangedSubview(card) }
        }
    }

    override func layoutSubviews() {
        let wide = bounds.width >= 900
        if wide != isWide {
            isWide = wide
            columnWidth.constant = wide ? Self.wideColumnWidth : Self.columnWidth
            arrangeCards()
        }
        keepPlace()
        let bottom = safeAreaInsets.bottom + 40
        bottomPadding.constant = bottom
        bottomHug.constant = bottom
        super.layoutSubviews()
        reportReveal()
    }

    /// Sizes the empty first screen to the view's height, so nothing of the notes shows at rest, and keeps the cards
    /// where they were when a rotation or a new window size moves the distance they travel.
    private func keepPlace() {
        let height = bounds.height
        guard abs(topSpacerHeight.constant - height) > 0.5 || coverRoom.constant != -barClearance else { return }
        let before = travel
        let wasResting = isResting
        topSpacerHeight.constant = height
        coverRoom.constant = -barClearance
        if let snap {
            endSnap()
            contentOffset.y = snap.rest == .notes ? travel : 0
            return
        }
        guard !wasResting, !isTracking, !isDecelerating else { return }
        contentOffset.y = max(contentOffset.y + travel - before, 0)
    }

    /// How far the content moves from rest until the first card sits just under the pinned bar.
    var travel: CGFloat {
        max(topSpacerHeight.constant - barClearance, 1)
    }

    /// How far the cards have come up, 0 at rest and 1 once they cover the screen.
    var reveal: CGFloat {
        min(max(contentOffset.y / travel, 0), 1)
    }

    var isResting: Bool { contentOffset.y <= 0.5 }

    func reportReveal() {
        let value = reveal
        guard abs(value - lastReveal) > 0.001 else { return }
        lastReveal = value
        onReveal?(value)
    }

    /// Brings the first card to just under the pinned bar.
    func showNotes(animated: Bool) {
        cancelNudge()
        layoutIfNeeded()
        guard animated else {
            stopMoving()
            setContentOffset(CGPoint(x: 0, y: restOffset(.notes)), animated: false)
            return
        }
        snap(to: .notes, velocity: 0, announcesLanding: false)
    }

    func showPlayer(animated: Bool) {
        cancelNudge()
        guard animated else {
            stopMoving()
            setContentOffset(.zero, animated: false)
            return
        }
        snap(to: .player, velocity: 0, announcesLanding: false)
    }

    /// Takes over where a drag lets go, `velocity` in points per millisecond and `target` where the scroll's own
    /// deceleration would stop: inside the first screen a spring carries the drag's speed to the player or the cards,
    /// past the first card the scroll keeps its momentum, and a fling back toward their top is caught there.
    func letGo(velocity: CGFloat, target: inout CGPoint) {
        stopsAtNotes = false
        let held = heldStill
        let speed = held ? 0 : velocity
        let landing = BehindTheSongLanding.after(
            offset: Double(contentOffset.y), velocity: Double(speed), proposed: Double(held ? contentOffset.y : target.y),
            travel: Double(travel)
        )
        switch landing {
        case .free:
            break
        case .stopAtNotes:
            stopsAtNotes = true
        case .spring(let rest):
            target = contentOffset
            snap(to: rest, velocity: Double(speed) * 1000, announcesLanding: true)
        }
    }

    /// Whether the finger had stopped before it let go. The scroll view keeps the speed of the last movement through a
    /// pause, so a drag held still and released would otherwise count as a flick.
    private var heldStill: Bool {
        guard let lastScroll else { return false }
        return CACurrentMediaTime() - lastScroll.time > 0.1
    }

    /// Follows every scroll, then reports the reveal: a fling back toward the top of the cards that reaches it leaves the
    /// scroll's own deceleration there and lands on a spring at the speed it arrived with, the way a list gives at its
    /// end.
    func didScroll() {
        let now = CACurrentMediaTime()
        let offset = contentOffset.y
        if stopsAtNotes, isDecelerating, !isTracking, offset <= travel {
            stopsAtNotes = false
            let speed = lastScroll.map { (offset - $0.offset) / max(now - $0.time, 1.0 / 240) } ?? 0
            setContentOffset(contentOffset, animated: false)
            snap(to: .notes, velocity: Double(speed), announcesLanding: false)
        }
        lastScroll = (offset, now)
        reportReveal()
    }

    /// A finger has landed on the player: a spring under way stops where it is, the way a scroll view stops its own
    /// momentum under a touch, so the drag that follows starts from what the finger sees instead of chasing it.
    func fingerDown() {
        guard let snap else { return }
        caughtRest = snap.rest
        endSnap()
    }

    /// The finger lifted: notes it caught and did not drag go on to the rest they were heading for.
    func fingerUp() {
        guard let rest = caughtRest else { return }
        caughtRest = nil
        guard snap == nil, !isTracking, !isDecelerating else { return }
        snap(to: rest, velocity: 0, announcesLanding: false)
    }

    /// Stops any spring or caught fling where the notes are, for a finger that takes hold of them.
    func stopMoving() {
        stopsAtNotes = false
        caughtRest = nil
        endSnap()
    }

    private func restOffset(_ rest: BehindTheSongRest) -> CGFloat {
        switch rest {
        case .player: 0
        case .notes: max(min(travel, contentSize.height - bounds.height), 0)
        }
    }

    /// Carries the notes to `rest` on the spring, starting at `velocity` points per second, one display frame at a time
    /// so the reveal, the shade and the bar follow it exactly as they follow a finger.
    private func snap(to rest: BehindTheSongRest, velocity: Double, announcesLanding: Bool) {
        let target = restOffset(rest)
        snap = Snap(
            rest: rest, target: target,
            spring: BehindTheSongSpring(displacement: Double(contentOffset.y - target), velocity: velocity),
            start: CACurrentMediaTime(), announcesLanding: announcesLanding
        )
        guard snapLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(stepSnap(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        snapLink = link
    }

    @objc private func stepSnap(_ link: CADisplayLink) {
        guard var snap else {
            endSnap()
            return
        }
        let time = link.targetTimestamp - snap.start
        let remaining = snap.spring.displacement(at: time)
        if !snap.landed, abs(remaining) < 1 || remaining * snap.spring.displacement <= 0 {
            snap.landed = true
            if snap.announcesLanding { onLand?(snap.rest) }
        }
        self.snap = snap
        guard !snap.spring.isSettled(at: time) else {
            endSnap()
            contentOffset.y = snap.target
            return
        }
        contentOffset.y = snap.target + CGFloat(remaining)
    }

    private func endSnap() {
        snap = nil
        snapLink?.invalidate()
        snapLink = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stopMoving() }
    }

    /// A short lift and fall the first time the notes exist, so the person sees there is more under the player.
    func nudge() {
        guard isResting, !UIAccessibility.isReduceMotionEnabled else { return }
        let lift = CGPoint(x: 0, y: min(140, bounds.height * 0.18))
        nudging = true
        UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0) {
            self.contentOffset = lift
        } completion: { _ in
            guard self.nudging else { return }
            UIView.animate(withDuration: 0.55, delay: 0.5, usingSpringWithDamping: 0.85, initialSpringVelocity: 0) {
                self.contentOffset = .zero
            } completion: { _ in
                self.nudging = false
            }
        }
    }

    /// Stops a nudge where it is, so its fall back to the player cannot undo a move the person asked for: Behind the
    /// Song chosen from the menu, Back, or a drag begun while the notes were still lifting.
    func cancelNudge() {
        guard nudging else { return }
        nudging = false
        let shown = layer.presentation()?.bounds.origin ?? contentOffset
        layer.removeAllAnimations()
        contentOffset = shown
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard point.y >= topSpacer.frame.maxY else { return nil }
        let hit = super.hitTest(point, with: event)
        return hit === self && point.y < column.frame.minY ? nil : hit
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panGestureRecognizer, let pan = gestureRecognizer as? UIPanGestureRecognizer,
              let host = pan.view else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        let translation = pan.translation(in: host)
        let drag = hypot(translation.x, translation.y) > 2 ? translation : pan.velocity(in: host)
        guard abs(drag.y) > abs(drag.x) else { return false }
        if isResting, drag.y > 0 { return false }
        guard allowsScroll?(pan.location(in: host), drag) ?? true else { return false }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

/// Reports a finger landing on and leaving the player before any gesture is recognised and without claiming the
/// touch, so Behind the Song can catch a spring under the finger the instant it lands.
final class BehindTheSongTouchWatch: UIGestureRecognizer, UIGestureRecognizerDelegate {

    var onDown: (() -> Void)?
    var onUp: (() -> Void)?

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if touches.count == (event.allTouches?.count ?? touches.count) { onDown?() }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        lift(touches, in: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        lift(touches, in: event)
    }

    /// Fails once the last finger is up, so the watch never stands between the player and its own gestures.
    private func lift(_ touches: Set<UITouch>, in event: UIEvent) {
        let remaining = (event.allTouches ?? []).filter { !touches.contains($0) && $0.phase != .ended && $0.phase != .cancelled }
        guard remaining.isEmpty else { return }
        onUp?()
        state = .failed
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}
