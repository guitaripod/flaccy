import FlaccyCore
import MidgarUI
import UIKit

/// An album on a line of its own: its place or its day, its cover, who and what, and its score beside a button.
final class DiscoverRowView: UIView {

    /// What stands before the cover.
    enum Lead: Hashable {
        /// Nothing, and what a card would say of the album stands under its artist.
        case nothing
        /// Its place in the ranking and how it moved.
        case place
        /// The day it comes out, as a calendar shows it.
        case leaf
    }

    static let height: CGFloat = Discover.Board.placeHeight
    private static let side: CGFloat = 50
    private static let gapBetweenLines: CGFloat = 1
    private static let gapOverWords: CGFloat = 6

    private static func titleFont(_ traits: UITraitCollection? = nil) -> UIFont { .scaled(.subheadline, size: 15, weight: .semibold, maxSize: 21, compatibleWith: traits) }
    private static func artistFont(_ traits: UITraitCollection? = nil) -> UIFont { .scaled(.footnote, size: 13, weight: .regular, maxSize: 18, compatibleWith: traits) }

    /// How tall a line with nothing before its cover is at the text size of `traits`, each of its words on one line.
    static func height(_ traits: UITraitCollection) -> CGFloat {
        let words = titleFont(traits).lineHeight.rounded(.up) + 2 * artistFont(traits).lineHeight.rounded(.up)
        return max(words + 2 * gapBetweenLines + 2 * gapOverWords, height)
    }

    private let face = DiscoverFace()
    private let cover = DiscoverCoverView(radius: 6)
    private let leadLabel = UILabel()
    private let underLabel = UILabel()
    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    private let factsLabel = UILabel()
    private let badge = DiscoverScoreBadge()
    private let corner = DiscoverCornerButton()
    private let wash = UIView()
    private lazy var lead = UIStackView(arrangedSubviews: [leadLabel, underLabel])
    /// As tall as its words on one line each, and taller where one of them goes on.
    private lazy var usual = heightAnchor.constraint(equalToConstant: Self.height)
    private lazy var least = heightAnchor.constraint(greaterThanOrEqualToConstant: Self.height)

    var onOpen: (() -> Void)?
    var onCorner: (() -> Void)?
    var menu: (() -> UIMenu?)? {
        get { face.menu }
        set { face.menu = newValue }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        dress()
        arrange()
        face.lifted = self
        face.onHold = { [weak self] isHeld in self?.wash.alpha = isHeld ? 1 : 0 }
        face.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.onOpen?()
        }, for: .touchUpInside)
        face.highlightsUnderPointer(cornerRadius: 10)
        corner.addAction(UIAction { [weak self] _ in self?.onCorner?() }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var zoomCover: UIView? { cover.zoomCover }

    private func dress() {
        leadLabel.textAlignment = .center
        leadLabel.adjustsFontSizeToFitWidth = true
        leadLabel.minimumScaleFactor = 0.6
        leadLabel.font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: .monospacedDigitSystemFont(ofSize: 20, weight: .bold), maximumPointSize: 26)
        underLabel.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .monospacedDigitSystemFont(ofSize: 11, weight: .semibold), maximumPointSize: 14)
        underLabel.textAlignment = .center
        titleLabel.font = Self.titleFont()
        artistLabel.font = Self.artistFont()
        artistLabel.textColor = .flaccySecondaryLabel
        factsLabel.font = Self.artistFont()
        for label in [leadLabel, underLabel, titleLabel, artistLabel, factsLabel] { label.adjustsFontForContentSizeCategory = true }
        usual.priority = .defaultHigh - 1
        lead.axis = .vertical
        lead.alignment = .fill
        lead.isUserInteractionEnabled = false
        corner.standsOnPage = true
        wash.backgroundColor = .flaccyQuaternaryFill
        wash.layer.cornerRadius = 10
        wash.layer.cornerCurve = .continuous
        wash.alpha = 0
        wash.isUserInteractionEnabled = false
    }

    private func arrange() {
        let words = UIStackView(arrangedSubviews: [titleLabel, artistLabel, factsLabel])
        words.axis = .vertical
        words.spacing = Self.gapBetweenLines
        let row = UIStackView(arrangedSubviews: [lead, cover, words, badge])
        row.alignment = .center
        row.spacing = 10
        row.isUserInteractionEnabled = false
        badge.setContentHuggingPriority(.required, for: .horizontal)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        for view in [wash, row, face, corner] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([wash, face].flatMap { view in
            [
                view.topAnchor.constraint(equalTo: topAnchor, constant: 2), view.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
                view.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -8), view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 8),
            ]
        } + [
            usual, least,
            row.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: Self.gapOverWords),
            lead.widthAnchor.constraint(equalToConstant: 34),
            cover.widthAnchor.constraint(equalToConstant: Self.side),
            cover.heightAnchor.constraint(equalToConstant: Self.side),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: corner.leadingAnchor, constant: 2),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            corner.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 6),
            corner.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    func show(_ look: DiscoverCardLook, lead kind: Lead) {
        cover.show(look.album, side: Self.side)
        titleLabel.text = look.words.title
        artistLabel.text = look.words.artist
        factsLabel.text = look.words.line
        factsLabel.textColor = look.words.isAboutThem ? .tintColor : .flaccySecondaryLabel
        factsLabel.isHidden = kind != .nothing || look.words.line.isEmpty
        for name in [titleLabel, artistLabel] { name.numberOfLines = kind == .nothing ? traitCollection.lines() : 1 }
        for height in [usual, least] { height.constant = kind == .nothing ? Self.height(traitCollection) : Self.height }
        badge.show(look.album.score)
        corner.job = DiscoverCornerButton.Job(look.place)
        lead.isHidden = kind == .nothing
        switch kind {
        case .nothing: break
        case .place:
            leadLabel.text = look.card.rank.formatted()
            underLabel.show(look.card.moved)
        case .leaf: showLeaf(look.album.date)
        }
        face.accessibilityLabel = look.words.spoken
        face.accessibilityCustomActions = [UIAccessibilityCustomAction(name: DiscoverCopy.corner(look.place)) { [weak self] _ in
            self?.onCorner?()
            return true
        }]
    }

    private func showLeaf(_ date: String) {
        let leaf = DiscoverCopy.leaf(date)
        leadLabel.text = leaf?.day ?? leaf?.month ?? String(date.prefix(4))
        underLabel.text = leaf?.day == nil ? nil : leaf?.month.localizedUppercase
        underLabel.isHidden = leaf?.day == nil
        underLabel.textColor = .discoverLoss
    }

    func reset() {
        cover.reset()
        onOpen = nil
        onCorner = nil
        menu = nil
    }
}

/// A list beside today's album on a stage: exactly as many lines as the stage is tall, so it never scrolls.
final class DiscoverListView: UIView {

    static let headingHeight: CGFloat = 44

    private let titleLabel = UILabel()
    private let button = UIButton(type: .system)
    private let column = UIStackView()
    private var rows: [DiscoverRowView] = []
    private var shelf: Discover.Shelf?
    weak var delegate: DiscoverShelfDelegate?

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.font = .scaled(.title3, size: 20, weight: .bold, maxSize: 26)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.8
        titleLabel.accessibilityTraits = .header
        var configuration = UIButton.Configuration.plain()
        configuration.sitFlush(vertical: 8)
        configuration.contentInsets.leading = 8
        configuration.title = DiscoverCopy.seeAll
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFont.scaled(.subheadline, size: 15, weight: .semibold, maxSize: 19)
            return attributes
        }
        button.configuration = configuration
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.addAction(UIAction { [weak self] _ in
            guard let self, let shelf else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            delegate?.open(.shelf(shelf.kind))
        }, for: .touchUpInside)
        let heading = UIStackView(arrangedSubviews: [titleLabel, button])
        heading.alignment = .firstBaseline
        heading.heightAnchor.constraint(equalToConstant: Self.headingHeight).isActive = true
        column.axis = .vertical
        for view in [heading, column] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: topAnchor),
            heading.leadingAnchor.constraint(equalTo: leadingAnchor),
            heading.trailingAnchor.constraint(equalTo: trailingAnchor),
            column.topAnchor.constraint(equalTo: heading.bottomAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Shows the first `most` albums of a shelf.
    func show(_ shelf: Discover.Shelf, most: Int, title: String, in world: Discover.World, _ person: Discover.Person, _ day: Discover.Day) {
        self.shelf = shelf
        titleLabel.text = title
        button.accessibilityLabel = "\(DiscoverCopy.seeAll), \(title)"
        let cards = shelf.cards.prefix(most)
        while rows.count < cards.count {
            let row = DiscoverRowView()
            rows.append(row)
            column.addArrangedSubview(row)
        }
        for (place, row) in rows.enumerated() {
            row.isHidden = place >= cards.count
            guard place < cards.count else {
                row.reset()
                continue
            }
            let card = cards[cards.startIndex + place]
            let lead: DiscoverRowView.Lead = shelf.kind == .soon ? .leaf : card.rank > 0 ? .place : .nothing
            row.show(DiscoverCardLook(card, on: shelf.kind, in: world, person, day), lead: lead)
            row.onOpen = { [weak self, weak row] in self?.delegate?.open(card.album) { row?.zoomCover } }
            row.onCorner = { [weak self] in self?.delegate?.pressCorner(of: card.album) }
            row.menu = { [weak self, weak row] in row.flatMap { self?.delegate?.menu(for: card.album, from: $0) } }
        }
    }
}
