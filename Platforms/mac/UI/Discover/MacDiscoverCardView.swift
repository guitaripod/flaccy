import AppKit
import FlaccyCore

/// An album of Discover's as it stands on a shelf or on a wall of the Mac: its cover with the critics' score, and under it
/// who and what, with its place where the shelf is a ranking. Under the pointer it lifts and shows what can be done with it.
final class MacDiscoverCardView: MacDiscoverTile {

    private static let lift: CGFloat = 3
    private static let gapUnderCover: CGFloat = 9
    private static let inset: CGFloat = 8

    private let lifted = NSView()
    private let cover = MacDiscoverCoverView(radius: 10, hasShadow: true)
    private let badge = MacDiscoverScoreBadge()
    private var corner: MacDiscoverCornerButton?
    private var hear: MacDiscoverCornerButton?
    /// Its place in a ranking and how it moved, made where there is one: every label is two views.
    private var ranking: (rank: NSTextField, move: NSTextField)?
    private let titleLabel = MacDiscoverText.label(13, .semibold)
    private let artistLabel = MacDiscoverText.label(12, .regular, .secondaryLabelColor)
    private let lineLabel = MacDiscoverText.label(12, .regular, .secondaryLabelColor)
    private var place = Discover.Place.none
    private var canHear = false

    /// Called when the button in the corner is pressed, and when half a minute of it is asked for.
    var onCorner: (() -> Void)?
    var onHear: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        lifted.wantsLayer = true
        addSubview(lifted)
        for view in [cover, badge, titleLabel, artistLabel, lineLabel] { lifted.addSubview(view) }
        cover.cast(0)
    }

    private func makeRanking() -> (rank: NSTextField, move: NSTextField) {
        let (rank, move) = (MacDiscoverText.label(20, .bold), MacDiscoverText.label(10.5, .semibold))
        rank.font = .monospacedDigitSystemFont(ofSize: 20, weight: .bold)
        move.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        for label in [rank, move] {
            label.alignment = .center
            lifted.addSubview(label)
        }
        ranking = (rank, move)
        return (rank, move)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static let lineHeights: [CGFloat] = [NSFont.systemFont(ofSize: 13, weight: .semibold), .systemFont(ofSize: 12), .systemFont(ofSize: 12)].map { MacDiscoverText.height($0) }

    /// How tall a card with a cover `side` wide is.
    static func height(side: CGFloat) -> CGFloat {
        side + gapUnderCover + lineHeights.reduce(0, +) + 2
    }

    override var isButton: Bool { false }
    override var ring: NSRect { cover.frame.offsetBy(dx: lifted.frame.minX, dy: lifted.frame.minY) }

    override func layout() {
        super.layout()
        lifted.frame = bounds
        let side = bounds.width
        cover.frame = NSRect(x: 0, y: bounds.height - side, width: side, height: side)
        badge.frame = NSRect(x: isReversed ? side - Self.inset - badge.width : Self.inset, y: cover.frame.minY + Self.inset, width: badge.width, height: MacDiscoverScoreBadge.height)
        layoutButtons()
        layoutWords()
    }

    private var isReversed: Bool { userInterfaceLayoutDirection == .rightToLeft }

    private func layoutButtons() {
        let size = MacDiscoverCornerButton.side
        var x = isReversed ? Self.inset : bounds.width - Self.inset - size
        for button in [corner, hear].compactMap(\.self) where !button.isHidden {
            button.frame = NSRect(x: x, y: cover.frame.minY + Self.inset, width: size, height: size)
            x += isReversed ? size + 6 : -(size + 6)
        }
    }

    private func layoutWords() {
        let ranking = ranking.flatMap { $0.rank.isHidden ? nil : $0 }
        let rank = ranking.map { min(max(MacDiscoverText.width(of: $0.rank), MacDiscoverText.width(of: $0.move), 20), bounds.width * 0.26) } ?? 0
        let start = ranking == nil ? 0 : rank + 8
        var y = cover.frame.minY - Self.gapUnderCover
        for (label, height) in zip([titleLabel, artistLabel, lineLabel], Self.lineHeights) {
            y -= height
            label.place(x: isReversed ? 0 : start, y: y, width: bounds.width - start, height: height)
            y -= 1
        }
        guard let ranking else { return }
        let x = isReversed ? bounds.width - rank : 0
        let (tall, low) = (MacDiscoverText.height(ranking.rank.font), MacDiscoverText.height(ranking.move.font))
        ranking.rank.place(x: x, y: cover.frame.minY - Self.gapUnderCover - tall + 4, width: rank, height: tall)
        ranking.move.place(x: x, y: ranking.rank.frame.minY - low + 1, width: rank, height: low)
    }

    func show(_ look: DiscoverCardLook) {
        cover.show(look.album, side: bounds.width)
        badge.score = look.album.score
        place = look.place
        canHear = look.album.apple > 0 && look.place != .owned
        titleLabel.stringValue = look.words.title
        artistLabel.stringValue = look.words.artist
        lineLabel.stringValue = look.words.line
        lineLabel.textColor = look.words.isAboutThem ? .flaccyAccent : .secondaryLabelColor
        showRank(of: look.card)
        toolTip = "\(look.words.title)\n\(look.words.artist)"
        dressButtons()
        needsLayout = true
        speak(look, canHear: canHear, corner: { [weak self] in self?.onCorner?() }, hear: { [weak self] in self?.onHear?() })
    }

    private func showRank(of card: Discover.Card) {
        guard card.rank > 0 else {
            ranking?.rank.isHidden = true
            ranking?.move.isHidden = true
            return
        }
        let ranking = ranking ?? makeRanking()
        ranking.rank.isHidden = false
        ranking.rank.stringValue = card.rank.formatted()
        ranking.move.show(card.moved)
    }

    /// Whether half a minute of this album is on.
    var isHeard = false {
        didSet {
            guard isHeard != oldValue else { return }
            dressButtons()
            needsLayout = true
        }
    }

    /// The buttons are made when the pointer first comes; the mark of a wanted album or an owned one and the sound of one that is heard
    /// stay without it.
    private func dressButtons() {
        let job = MacDiscoverCornerButton.Job(place)
        if isHovered || job.isAMark {
            let button = corner ?? button { [weak self] in self?.onCorner?() }
            corner = button
            button.job = job
            button.isHidden = false
        } else {
            corner?.isHidden = true
        }
        if canHear, isHovered || isHeard {
            let button = hear ?? button { [weak self] in self?.onHear?() }
            hear = button
            button.job = isHeard ? .pause : .hear
            button.isHidden = false
        } else {
            hear?.isHidden = true
        }
    }

    private func button(_ press: @escaping () -> Void) -> MacDiscoverCornerButton {
        let button = MacDiscoverCornerButton(.want)
        button.onClick = press
        lifted.addSubview(button)
        return button
    }

    override func stateDidChange() {
        dressButtons()
        layoutButtons()
        let isRaised = isHovered && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.16)
        lifted.layer?.transform = CATransform3DMakeTranslation(0, isRaised ? Self.lift : 0, 0)
        cover.cast(isHovered ? 1 : 0)
        CATransaction.commit()
        lifted.alphaValue = isPressed ? 0.86 : 1
    }

    override func reset() {
        super.reset()
        onCorner = nil
        onHear = nil
        cover.reset()
    }
}
