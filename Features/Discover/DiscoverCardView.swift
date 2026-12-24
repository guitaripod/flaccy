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
    private let rankColumn = UIStackView()

    /// Called when the button in the corner is pressed.
    var onCorner: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        cover.liftsUnderPointer(cornerRadius: 10)
        dressLabels()
        arrange()
        corner.addAction(UIAction { [weak self] _ in self?.onCorner?() }, for: .touchUpInside)
        isAccessibilityElement = true
        accessibilityTraits = .button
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
        rankLabel.adjustsFontSizeToFitWidth = true
        rankLabel.minimumScaleFactor = 0.6
        for label in [titleLabel, artistLabel, lineLabel, rankLabel, moveLabel] { label.adjustsFontForContentSizeCategory = true }
    }

    private func arrange() {
        rankColumn.axis = .vertical
        rankColumn.alignment = .center
        rankColumn.addArrangedSubview(rankLabel)
        rankColumn.addArrangedSubview(moveLabel)
        rankColumn.setContentHuggingPriority(.required, for: .horizontal)
        let words = UIStackView(arrangedSubviews: [titleLabel, artistLabel, lineLabel])
        words.axis = .vertical
        words.spacing = Self.gapBetweenLines
        let foot = UIStackView(arrangedSubviews: [rankColumn, words])
        foot.alignment = .top
        foot.spacing = 8
        for view in [cover, foot, badge, corner] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let ends = foot.bottomAnchor.constraint(equalTo: bottomAnchor)
        ends.priority = .defaultLow
        NSLayoutConstraint.activate([
            cover.topAnchor.constraint(equalTo: topAnchor),
            cover.leadingAnchor.constraint(equalTo: leadingAnchor),
            cover.trailingAnchor.constraint(equalTo: trailingAnchor),
            cover.heightAnchor.constraint(equalTo: cover.widthAnchor),
            badge.leadingAnchor.constraint(equalTo: cover.leadingAnchor, constant: 7),
            badge.bottomAnchor.constraint(equalTo: cover.bottomAnchor, constant: -7),
            corner.trailingAnchor.constraint(equalTo: cover.trailingAnchor),
            corner.bottomAnchor.constraint(equalTo: cover.bottomAnchor),
            foot.topAnchor.constraint(equalTo: cover.bottomAnchor, constant: Self.gapUnderCover),
            foot.leadingAnchor.constraint(equalTo: leadingAnchor),
            foot.trailingAnchor.constraint(equalTo: trailingAnchor),
            foot.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor), ends,
            rankColumn.widthAnchor.constraint(greaterThanOrEqualToConstant: 18),
            rankColumn.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.24),
        ])
    }

    func show(_ look: DiscoverCardLook, side: CGFloat) {
        cover.show(look.album, side: side)
        badge.show(look.album.score)
        corner.job = DiscoverCornerButton.Job(look.place)
        titleLabel.text = look.words.title
        artistLabel.text = look.words.artist
        lineLabel.text = look.words.line
        lineLabel.textColor = look.words.isAboutThem ? .tintColor : .flaccySecondaryLabel
        rankColumn.isHidden = look.card.rank == 0
        rankLabel.text = look.card.rank.formatted()
        moveLabel.show(look.card.moved)
        accessibilityLabel = look.words.spoken
        accessibilityCustomActions = [UIAccessibilityCustomAction(name: DiscoverCopy.corner(look.place)) { [weak self] _ in
            self?.onCorner?()
            return true
        }]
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
        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)
        let ends = card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ends.priority = .almostRequired
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor), ends,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var zoomCover: UIView? { card.cover.zoomCover }

    override var isHighlighted: Bool {
        didSet { contentView.midgarShowsPress(isHighlighted) }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        card.cover.reset()
        card.onCorner = nil
    }
}
