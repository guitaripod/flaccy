import FlaccyCore
import MidgarUI
import UIKit

/// An album of Discover's as it stands on a shelf or on a wall: its cover with the critics' score and a button in the
/// corner, and under it who and what, with its place where the shelf is a ranking.
final class DiscoverCardView: UIView {

    private static let gapUnderCover: CGFloat = 8
    private static let gapBetweenLines: CGFloat = 1

    let cover = DiscoverCoverView(radius: 10)
    private let badge = DiscoverScoreBadge()
    private let corner = DiscoverCornerButton()
    private let rankLabel = UILabel()
    private let moveLabel = UILabel()
    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    private let lineLabel = UILabel()
    private var look: DiscoverCardLook?

    /// Called when the button in the corner is pressed.
    var onCorner: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        cover.liftsUnderPointer(cornerRadius: 10)
        dressLabels()
        for view in [cover, badge, corner, rankLabel, moveLabel, titleLabel, artistLabel, lineLabel] { addSubview(view) }
        corner.addAction(UIAction { [weak self] _ in self?.onCorner?() }, for: .touchUpInside)
        isAccessibilityElement = true
        accessibilityTraits = .button
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitLayoutDirection.self]) { (card: DiscoverCardView, _) in card.setNeedsLayout() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static func titleFont(_ traits: UITraitCollection? = nil) -> UIFont { .scaled(.subheadline, size: 14, weight: .semibold, maxSize: 24, compatibleWith: traits) }
    private static func artistFont(_ traits: UITraitCollection? = nil) -> UIFont { .scaled(.caption1, size: 13, weight: .regular, maxSize: 21, compatibleWith: traits) }
    private static func lineFont(_ traits: UITraitCollection? = nil) -> UIFont { .scaled(.caption1, size: 12, weight: .regular, maxSize: 20, compatibleWith: traits) }

    /// How tall a card with a cover `side` wide is at the text size of `traits`, both names with every line they may take.
    static func height(side: CGFloat, traits: UITraitCollection) -> CGFloat {
        let names = [titleFont(traits), artistFont(traits)].reduce(0) { $0 + ($1.lineHeight * CGFloat(traits.lines())).rounded(.up) }
        return (side + gapUnderCover + 2 * gapBetweenLines + names + lineFont(traits).lineHeight.rounded(.up)).rounded(.up)
    }

    private func dressLabels() {
        titleLabel.font = Self.titleFont()
        artistLabel.font = Self.artistFont()
        artistLabel.textColor = .flaccySecondaryLabel
        for name in [titleLabel, artistLabel] { name.setLines() }
        lineLabel.font = Self.lineFont()
        rankLabel.font = UIFontMetrics(forTextStyle: .title2).scaledFont(for: .monospacedDigitSystemFont(ofSize: 22, weight: .bold), maximumPointSize: 32)
        moveLabel.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .monospacedDigitSystemFont(ofSize: 11, weight: .semibold), maximumPointSize: 16)
        for label in [rankLabel, moveLabel] { label.textAlignment = .center }
        rankLabel.adjustsFontSizeToFitWidth = true
        rankLabel.minimumScaleFactor = 0.6
        for label in [titleLabel, artistLabel, lineLabel, rankLabel, moveLabel] { label.adjustsFontForContentSizeCategory = true }
    }

    /// Everything is placed by hand: a wall hangs hundreds of these while it is thrown, and each solved its layout anew.
    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        let isReversed = effectiveUserInterfaceLayoutDirection == .rightToLeft
        func put(_ view: UIView, _ x: CGFloat, _ y: CGFloat, _ size: CGSize) {
            let frame = CGRect(origin: CGPoint(x: isReversed ? width - x - size.width : x, y: y), size: size)
            if view.frame != frame { view.frame = frame }
        }
        put(cover, 0, 0, CGSize(width: width, height: width))
        let mark = badge.intrinsicContentSize
        if !badge.isHidden { put(badge, 7, width - 7 - mark.height, mark) }
        put(corner, width - DiscoverCornerButton.reach, width - DiscoverCornerButton.reach, CGSize(width: DiscoverCornerButton.reach, height: DiscoverCornerButton.reach))
        var (x, y) = (CGFloat(0), width + Self.gapUnderCover)
        if !rankLabel.isHidden {
            let wants = [rankLabel, moveLabel].filter { !$0.isHidden }.map { $0.intrinsicContentSize.width.rounded(.up) }.max() ?? 0
            let column = min(max(wants, 18), (width * 0.24).rounded(.down))
            let tall = rankLabel.font.lineHeight.rounded(.up)
            put(rankLabel, 0, y, CGSize(width: column, height: tall))
            put(moveLabel, 0, y + tall, CGSize(width: column, height: moveLabel.font.lineHeight.rounded(.up)))
            x = column + 8
        }
        for label in [titleLabel, artistLabel, lineLabel] {
            let tall = Self.height(of: label, in: width - x)
            put(label, x, y, CGSize(width: width - x, height: tall))
            y += tall + Self.gapBetweenLines
        }
    }

    private static func height(of label: UILabel, in width: CGFloat) -> CGFloat {
        guard label.numberOfLines != 1, label.text?.isEmpty == false else { return label.font.lineHeight.rounded(.up) }
        return label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up)
    }

    /// As tall as the names it has make it at the width it is offered.
    override func systemLayoutSizeFitting(
        _ targetSize: CGSize, withHorizontalFittingPriority horizontal: UILayoutPriority, verticalFittingPriority vertical: UILayoutPriority
    ) -> CGSize {
        bounds.size.width = targetSize.width
        setNeedsLayout()
        layoutIfNeeded()
        return CGSize(width: targetSize.width, height: lineLabel.frame.maxY)
    }

    func show(_ look: DiscoverCardLook, side: CGFloat) {
        cover.show(look.album, side: side)
        badge.show(look.album.score)
        corner.job = DiscoverCornerButton.Job(look.place)
        guard look != self.look else { return }
        self.look = look
        titleLabel.text = look.words.title
        artistLabel.text = look.words.artist
        lineLabel.text = look.words.line
        lineLabel.textColor = look.words.isAboutThem ? .tintColor : .flaccySecondaryLabel
        rankLabel.isHidden = look.card.rank == 0
        if !rankLabel.isHidden { rankLabel.text = look.card.rank.formatted() }
        moveLabel.show(look.card.moved)
        if rankLabel.isHidden { moveLabel.isHidden = true }
        setNeedsLayout()
    }

    override var accessibilityLabel: String? {
        get { look?.words.spoken }
        set {}
    }

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            guard let look else { return nil }
            return [UIAccessibilityCustomAction(name: DiscoverCopy.corner(look.place)) { [weak self] _ in
                self?.onCorner?()
                return true
            }]
        }
        set {}
    }
}

extension UILabel {

    /// Says how an album moved in a ranking: places won in green, places lost in red, and a dot for a new one.
    func show(_ move: Discover.Move) {
        isHidden = move == .unsaid
        switch move {
        case .unsaid: text = nil
        case .same: (text, textColor) = ("\u{2013}", .flaccyTertiaryLabel)
        case .new: (text, textColor) = ("\u{25CF}", .tintColor)
        case .up(let places): (text, textColor) = ("\u{25B2}\(places.formatted())", .discoverGain)
        case .down(let places): (text, textColor) = ("\u{25BC}\(places.formatted())", .discoverLoss)
        }
    }
}

/// A card in a collection, on a shelf or on a wall.
final class DiscoverCardCell: UICollectionViewCell, CoverZoomSource {

    static let reuseID = "DiscoverCardCell"
    let card = DiscoverCardView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        card.frame = contentView.bounds
        card.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(card)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var zoomCover: UIView? { card.cover.zoomCover }

    override var isHighlighted: Bool {
        didSet { contentView.midgarShowsPress(isHighlighted) }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        card.cover.rest()
        card.onCorner = nil
    }

    /// A line of albums already knows how tall it is, except at the accessibility text sizes, where a name may go on.
    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        guard traitCollection.preferredContentSizeCategory.isAccessibilityCategory else { return layoutAttributes }
        layoutAttributes.size.height = card.systemLayoutSizeFitting(layoutAttributes.size, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        return layoutAttributes
    }
}
