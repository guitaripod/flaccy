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
    /// A drag has come to rest on the player or the cards after the finger let go.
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
    private var heading: BehindTheSongRest?
    private var caughtRest: BehindTheSongRest?
    private var awaitsLanding = false
    private var lastScrollTime: CFTimeInterval = 0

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
        if let rest = heading {
            stopMoving()
            contentOffset.y = rest == .notes ? travel : 0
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
        move(to: .notes, animated: animated)
    }

    func showPlayer(animated: Bool) {
        move(to: .player, animated: animated)
    }

    private func move(to rest: BehindTheSongRest, animated: Bool) {
        cancelNudge()
        layoutIfNeeded()
        awaitsLanding = false
        guard animated else {
            stopMoving()
            setContentOffset(CGPoint(x: 0, y: restOffset(rest)), animated: false)
            return
        }
        glide(to: rest)
    }

    /// Takes over where a drag lets go, `velocity` in points per millisecond and `target` where the scroll's own
    /// deceleration would stop. The scroll keeps its momentum; inside the first screen the point it decelerates to
    /// becomes the player or the first card, and a release with nothing to carry it there glides instead.
    func letGo(velocity: CGFloat, target: inout CGPoint) {
        awaitsLanding = true
        let speed = heldStill ? 0 : velocity
        guard let landing = BehindTheSongLanding.after(
            offset: Double(contentOffset.y), velocity: Double(speed), proposed: Double(heldStill ? contentOffset.y : target.y),
            travel: Double(travel)
        ) else {
            heading = nil
            return
        }
        heading = landing.rest
        switch landing.motion {
        case .decelerate:
            target.y = restOffset(landing.rest)
        case .glide:
            target = contentOffset
            DispatchQueue.main.async { [weak self] in
                guard let self, self.heading == landing.rest, !self.isTracking else { return }
                self.glide(to: landing.rest)
            }
        }
    }

    /// Whether the finger had stopped before it let go. The scroll view keeps the speed of the last movement through a
    /// pause, so a drag held still and released would otherwise count as a flick.
    private var heldStill: Bool {
        CACurrentMediaTime() - lastScrollTime > 0.1
    }

    /// Moves the notes to `rest` with the scroll view's own animation, which a touch on the notes stops like any scroll.
    private func glide(to rest: BehindTheSongRest) {
        heading = rest
        let target = CGPoint(x: 0, y: restOffset(rest))
        guard abs(target.y - contentOffset.y) > 0.5 else {
            settle()
            return
        }
        setContentOffset(target, animated: true)
    }

    func didScroll() {
        lastScrollTime = CACurrentMediaTime()
        reportReveal()
    }

    /// The scroll may have stopped by itself: once it rests on the player or the first card it reports that rest, once,
    /// for a drag that let go. A stop between them is only the pause before a glide, and changes nothing.
    func settle() {
        reportReveal()
        guard !isTracking, !isDecelerating else { return }
        let offset = contentOffset.y
        let rest: BehindTheSongRest
        if offset <= 0.5 {
            rest = .player
        } else if abs(offset - restOffset(.notes)) <= 0.5 {
            rest = .notes
        } else {
            return
        }
        heading = nil
        guard awaitsLanding else { return }
        awaitsLanding = false
        onLand?(rest)
    }

    /// A finger has started a drag: whatever was moving is now the finger's.
    func dragBegan() {
        cancelNudge()
        heading = nil
        caughtRest = nil
        awaitsLanding = false
    }

    /// A finger has landed on the player while the notes move between it and the cards: they stop where they are, as
    /// a scroll stops its own momentum under a touch, since a touch on the player itself never reaches the scroll view.
    func fingerDown() {
        guard let rest = heading, !isTracking else { return }
        caughtRest = rest
        stopMoving()
    }

    /// The finger lifted without dragging: notes it caught between the player and the cards go on to where they were
    /// heading.
    func fingerUp() {
        guard let rest = caughtRest else { return }
        caughtRest = nil
        guard !isTracking, !isDecelerating, contentOffset.y > 0.5, contentOffset.y < travel - 0.5 else { return }
        glide(to: rest)
    }

    /// Stops the notes where they are, for a finger that takes hold of them.
    func stopMoving() {
        heading = nil
        caughtRest = nil
        setContentOffset(contentOffset, animated: false)
    }

    private func restOffset(_ rest: BehindTheSongRest) -> CGFloat {
        switch rest {
        case .player: 0
        case .notes: max(min(travel, contentSize.height - bounds.height), 0)
        }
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
/// touch, so Behind the Song can stop under the finger the instant it lands, even where the finger is on the player.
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
