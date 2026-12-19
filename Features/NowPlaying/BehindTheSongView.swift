import FlaccyCore
import UIKit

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
        let target = max(min(travel, contentSize.height - bounds.height), 0)
        setContentOffset(CGPoint(x: 0, y: target), animated: animated)
    }

    /// Where a drag let go inside the first screen comes to rest: the notes either cover the player or leave it, never
    /// hang half over it. Past the first card the scroll runs free.
    func settledOffset(proposed: CGFloat, velocity: CGFloat) -> CGFloat {
        guard proposed > 0.5, proposed < travel - 0.5 else { return proposed }
        if velocity > 0.25 { return travel }
        if velocity < -0.25 { return 0 }
        return proposed > travel / 2 ? travel : 0
    }

    func showPlayer(animated: Bool) {
        cancelNudge()
        setContentOffset(.zero, animated: animated)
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
