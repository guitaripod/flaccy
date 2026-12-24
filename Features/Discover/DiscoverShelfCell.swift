import FlaccyCore
import MidgarUI
import UIKit

/// What a shelf asks of the page it stands on.
protocol DiscoverShelfDelegate: AnyObject {
    func open(_ album: Int, from cover: @escaping () -> UIView?)
    func open(_ wall: DiscoverWall)
    func pressCorner(of album: Int)
    func menu(for album: Int, from source: UIView) -> UIMenu?
}

/// The name of a shelf over what it means, with the way to all of it. Words too long for one line go on in another, and one
/// word wider than its line has the whole name drawn smaller.
final class DiscoverShelfHeader: UIView {

    private let titleLabel = WholeWordLabel()
    private let subtitleLabel = UILabel()
    private let button = UIButton(type: .system)
    private var titleEnd: (atButton: NSLayoutConstraint, atEdge: NSLayoutConstraint)!
    var onSeeAll: (() -> Void)?

    private static let gapUnderTitle: CGFloat = 1
    private static let gapBesideButton: CGFloat = 16
    private static let smallestName: CGFloat = 0.7

    private static func titleFont(_ traits: UITraitCollection? = nil) -> UIFont { .scaled(.title3, size: 22, weight: .bold, maxSize: 30, compatibleWith: traits) }
    private static func subtitleFont(_ traits: UITraitCollection? = nil) -> UIFont { .scaled(.footnote, size: 13, weight: .regular, maxSize: 21, compatibleWith: traits) }
    private static func buttonFont(_ traits: UITraitCollection? = nil) -> UIFont { .scaled(.subheadline, size: 15, weight: .semibold, maxSize: 21, compatibleWith: traits) }

    /// How tall it is at the text size of `traits` when neither line has to go on in another.
    static func height(_ traits: UITraitCollection) -> CGFloat {
        titleFont(traits).lineHeight.rounded(.up) + subtitleFont(traits).lineHeight.rounded(.up) + gapUnderTitle
    }

    /// How tall it is around these words in `width`.
    static func height(title: String, subtitle: String, hasButton: Bool, width: CGFloat, traits: UITraitCollection) -> CGFloat {
        let button = hasButton ? size(of: DiscoverCopy.seeAll, buttonFont(traits)).width + gapBesideButton : 0
        let words = nameHeight(title, titleFont(traits), in: width - button) + size(of: subtitle, subtitleFont(traits), in: width).height
        return max(words + gapUnderTitle, height(traits))
    }

    /// How tall a shelf's name is in `width` as `WholeWordLabel` draws it.
    private static func nameHeight(_ name: String, _ font: UIFont, in width: CGFloat) -> CGFloat {
        let widest = WholeWords.widestPiece(of: NSAttributedString(string: name, attributes: [.font: font]))
        let scale = WholeWords.scale(of: widest, in: width, smallest: smallestName)
        return (size(of: name, font, in: width / scale).height * scale).rounded(.up)
    }

    private static func size(of text: String, _ font: UIFont, in width: CGFloat = .greatestFiniteMagnitude) -> CGSize {
        let room = CGSize(width: width, height: .greatestFiniteMagnitude)
        let size = (text as NSString).boundingRect(with: room, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil).size
        return CGSize(width: size.width.rounded(.up), height: size.height.rounded(.up))
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.font = Self.titleFont()
        titleLabel.accessibilityTraits = .header
        subtitleLabel.font = Self.subtitleFont()
        subtitleLabel.textColor = .flaccySecondaryLabel
        for label in [titleLabel, subtitleLabel] {
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
            label.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        var configuration = UIButton.Configuration.plain()
        configuration.sitFlush(vertical: 8)
        configuration.contentInsets.leading = 8
        configuration.title = DiscoverCopy.seeAll
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = Self.buttonFont()
            return attributes
        }
        button.configuration = configuration
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.onSeeAll?()
        }, for: .touchUpInside)
        for view in [titleLabel, subtitleLabel, button] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        titleEnd = (
            titleLabel.trailingAnchor.constraint(equalTo: button.leadingAnchor, constant: 8 - Self.gapBesideButton),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor)
        )
        let ends = bottomAnchor.constraint(equalTo: subtitleLabel.bottomAnchor)
        ends.priority = .defaultHigh
        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: Self.gapUnderTitle),
            subtitleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            button.trailingAnchor.constraint(equalTo: trailingAnchor),
            button.firstBaselineAnchor.constraint(equalTo: titleLabel.firstBaselineAnchor),
            titleEnd.atButton, ends,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(title: String, subtitle: String, onSeeAll: (() -> Void)?) {
        titleLabel.text = title
        subtitleLabel.text = subtitle
        button.isHidden = onSeeAll == nil
        titleEnd.atButton.isActive = onSeeAll != nil
        titleEnd.atEdge.isActive = onSeeAll == nil
        button.accessibilityLabel = "\(DiscoverCopy.seeAll), \(title)"
        self.onSeeAll = onSeeAll
    }
}

/// A shelf: its name and a row of albums or of doors that scrolls sideways.
final class DiscoverShelfView: UIView {

    /// Everything a shelf shows, worked out before it is drawn.
    struct Content {
        let title: String
        let subtitle: String
        let cards: [Discover.Card]
        let doors: [Discover.Door]
        /// What the shelf is, whose words its cards speak in; `nil` for one on an album's page.
        let kind: Discover.ShelfKind?
        /// Where See All leads.
        let wall: DiscoverWall?
        let world: Discover.World
        let person: Discover.Person
        let day: Discover.Day
        let size: Size
    }

    /// How big its parts are.
    struct Size: Equatable {
        let cover: CGFloat
        var between = DiscoverMetrics.gapBetweenCards
        let card: CGFloat
        /// How tall the words over the row are, or `nil` for as tall as they turn out.
        var header: CGFloat?
        /// What is left free before the first cover and after the last, which on a line that shelves share differs.
        let leading: CGFloat
        let trailing: CGFloat

        /// How tall the shelf is, its words counted as far as their height is known.
        var height: CGFloat { (header ?? 0) + DiscoverMetrics.gapUnderHeader + card }
    }

    private let header = DiscoverShelfHeader()
    private let flow = MirroredFlowLayout()
    private lazy var row = UICollectionView(frame: .zero, collectionViewLayout: flow)
    private var headerSides: (leading: NSLayoutConstraint, trailing: NSLayoutConstraint)!
    private var headerHeight: NSLayoutConstraint!
    private var rowHeight: NSLayoutConstraint!
    private(set) var content: Content?
    private var fetching: [IndexPath: Task<Void, Never>] = [:]
    weak var delegate: DiscoverShelfDelegate?

    /// How far the row has been moved from its first item, which the page keeps while the shelf is off screen. A row that begins
    /// at the right in Arabic counts from there by itself.
    var travelled: CGFloat {
        get { row.contentOffset.x }
        set {
            row.layoutIfNeeded()
            row.contentOffset.x = min(newValue, max(row.contentSize.width - row.bounds.width, 0))
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        flow.scrollDirection = .horizontal
        row.backgroundColor = .clear
        row.showsHorizontalScrollIndicator = false
        row.alwaysBounceHorizontal = true
        row.contentInsetAdjustmentBehavior = .never
        row.clipsToBounds = false
        row.allowsFocus = true
        row.remembersLastFocusedIndexPath = true
        row.dataSource = self
        row.delegate = self
        row.prefetchDataSource = self
        row.register(DiscoverCardCell.self, forCellWithReuseIdentifier: DiscoverCardCell.reuseID)
        row.register(DiscoverDoorCell.self, forCellWithReuseIdentifier: DiscoverDoorCell.reuseID)
        for view in [header, row] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        headerSides = (header.leadingAnchor.constraint(equalTo: leadingAnchor), header.trailingAnchor.constraint(equalTo: trailingAnchor))
        headerHeight = header.heightAnchor.constraint(equalToConstant: 0)
        rowHeight = row.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            headerSides.leading, headerSides.trailing, rowHeight,
            row.topAnchor.constraint(equalTo: header.bottomAnchor, constant: DiscoverMetrics.gapUnderHeader),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Shows a shelf. The one already on is only dressed again, so what is under the finger stays where it is.
    func show(_ content: Content) {
        let isSame = self.content.map { $0.cards == content.cards && $0.doors == content.doors && $0.size == content.size } ?? false
        self.content = content
        let size = content.size
        headerSides.leading.constant = size.leading
        headerSides.trailing.constant = -size.trailing
        rowHeight.constant = size.card
        headerHeight.isActive = size.header != nil
        headerHeight.constant = size.header ?? 0
        header.show(title: content.title, subtitle: content.subtitle, onSeeAll: content.wall.map { wall in { [weak self] in self?.delegate?.open(wall) } })
        flow.itemSize = CGSize(width: size.cover, height: size.card)
        flow.minimumLineSpacing = size.between
        flow.sectionInset = UIEdgeInsets(top: 0, left: size.leading, bottom: 0, right: size.trailing)
        if isSame {
            row.reconfigureItems(at: row.indexPathsForVisibleItems)
        } else {
            row.reloadData()
        }
    }

    func forgetFetches() {
        fetching.values.forEach { $0.cancel() }
        fetching = [:]
    }
}

extension DiscoverShelfView: UICollectionViewDataSource, UICollectionViewDataSourcePrefetching {

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        guard let content else { return 0 }
        return content.doors.isEmpty ? content.cards.count : content.doors.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let content else { return UICollectionViewCell() }
        guard content.doors.isEmpty else {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: DiscoverDoorCell.reuseID, for: indexPath) as! DiscoverDoorCell
            cell.show(content.doors[indexPath.item], in: content.world, side: content.size.cover)
            return cell
        }
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: DiscoverCardCell.reuseID, for: indexPath) as! DiscoverCardCell
        let card = content.cards[indexPath.item]
        cell.card.show(DiscoverCardLook(card, on: content.kind, in: content.world, content.person, content.day), side: content.size.cover)
        cell.card.onCorner = { [weak self] in self?.delegate?.pressCorner(of: card.album) }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        guard let content, content.doors.isEmpty else { return }
        let pixels = Int((content.size.cover * max(traitCollection.displayScale, 1)).rounded(.up))
        for path in indexPaths where content.cards.indices.contains(path.item) && fetching[path] == nil {
            let art = content.world.album(content.cards[path.item].album).art
            fetching[path] = Task { _ = await DiscoverCovers.shared.cover(art, pixels: pixels) }
        }
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        for path in indexPaths { fetching.removeValue(forKey: path)?.cancel() }
    }
}

extension DiscoverShelfView: UICollectionViewDelegate {

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let content else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if content.doors.isEmpty {
            let album = content.cards[indexPath.item].album
            delegate?.open(album) { [weak self] in self?.coverOnScreen(of: album) }
        } else {
            delegate?.open(DiscoverWall(content.doors[indexPath.item]))
        }
    }

    /// The cover of an album wherever it stands in the row by now.
    private func coverOnScreen(of album: Int) -> UIView? {
        guard let place = content?.cards.firstIndex(where: { $0.album == album }) else { return nil }
        return row.zoomCover(at: IndexPath(item: place, section: 0))
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let content, content.doors.isEmpty, let path = indexPaths.first, let cell = collectionView.cellForItem(at: path) else { return nil }
        let album = content.cards[path.item].album
        return UIContextMenuConfiguration(identifier: path as NSIndexPath, previewProvider: nil) { [weak self] _ in self?.delegate?.menu(for: album, from: cell) }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfiguration configuration: UIContextMenuConfiguration, highlightPreviewForItemAt indexPath: IndexPath) -> UITargetedPreview? {
        collectionView.zoomCover(at: indexPath).map { UITargetedPreview(view: $0) }
    }
}

/// A row that begins at the right in Arabic.
final class MirroredFlowLayout: UICollectionViewFlowLayout {
    override var flipsHorizontallyInOppositeLayoutDirection: Bool { true }
}

/// A shelf on Discover's page.
final class DiscoverShelfCell: UICollectionViewCell {

    static let reuseID = "DiscoverShelfCell"
    let shelf = DiscoverShelfView()

    var kind: Discover.ShelfKind? { shelf.content?.kind }

    override init(frame: CGRect) {
        super.init(frame: frame)
        shelf.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(shelf)
        NSLayoutConstraint.activate([
            shelf.topAnchor.constraint(equalTo: contentView.topAnchor),
            shelf.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            shelf.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Shows `content`. Shelves that share a line each keep to their lane of it.
    func show(_ content: DiscoverShelfView.Content, isShared: Bool) {
        contentView.clipsToBounds = isShared
        shelf.show(content)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        shelf.forgetFetches()
    }
}
