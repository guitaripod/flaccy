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

/// The name of a shelf over what it means, with the way to all of it.
final class DiscoverShelfHeader: UIView {

    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let button = UIButton(type: .system)
    var onSeeAll: (() -> Void)?

    private static func titleFont(_ traits: UITraitCollection? = nil) -> UIFont { .scaled(.title3, size: 22, weight: .bold, maxSize: 30, for: traits) }
    private static func subtitleFont(_ traits: UITraitCollection? = nil) -> UIFont { .scaled(.footnote, size: 13, weight: .regular, maxSize: 21, for: traits) }

    /// How tall it is at the text size of `traits`.
    static func height(_ traits: UITraitCollection) -> CGFloat {
        titleFont(traits).lineHeight.rounded(.up) + subtitleFont(traits).lineHeight.rounded(.up) + 1
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.font = Self.titleFont()
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.8
        titleLabel.accessibilityTraits = .header
        subtitleLabel.font = Self.subtitleFont()
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.textColor = .flaccySecondaryLabel
        var configuration = UIButton.Configuration.plain()
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 0)
        configuration.title = DiscoverCopy.seeAll
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFont.scaled(.subheadline, size: 15, weight: .semibold, maxSize: 21)
            return attributes
        }
        button.configuration = configuration
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.onSeeAll?()
        }, for: .touchUpInside)
        let words = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        words.axis = .vertical
        words.spacing = 1
        for view in [words, button] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            words.topAnchor.constraint(equalTo: topAnchor),
            words.leadingAnchor.constraint(equalTo: leadingAnchor),
            words.trailingAnchor.constraint(lessThanOrEqualTo: button.leadingAnchor, constant: -8),
            button.trailingAnchor.constraint(equalTo: trailingAnchor),
            button.firstBaselineAnchor.constraint(equalTo: titleLabel.firstBaselineAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(title: String, subtitle: String, onSeeAll: (() -> Void)?) {
        titleLabel.text = title
        subtitleLabel.text = subtitle
        button.isHidden = onSeeAll == nil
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
        let header: CGFloat
        /// What is left free before the first cover and after the last, which on a line that shelves share differs.
        let leading: CGFloat
        let trailing: CGFloat

        var height: CGFloat { header + DiscoverMetrics.gapUnderHeader + card }
    }

    private let header = DiscoverShelfHeader()
    private let flow = MirroredFlowLayout()
    private lazy var row = UICollectionView(frame: .zero, collectionViewLayout: flow)
    private var headerSides: (leading: NSLayoutConstraint, trailing: NSLayoutConstraint)!
    private var headerHeight: NSLayoutConstraint!
    private(set) var content: Content?
    private var fetching: [IndexPath: Task<Void, Never>] = [:]
    weak var delegate: DiscoverShelfDelegate?

    /// How far the row is scrolled, which the page keeps while the shelf is off screen.
    var offset: CGFloat {
        get { row.contentOffset.x }
        set {
            row.layoutIfNeeded()
            row.contentOffset.x = min(newValue, max(row.contentSize.width - row.bounds.width, 0))
        }
    }

    /// Where the row begins: its left end, or in Arabic its right one.
    var start: CGFloat {
        guard effectiveUserInterfaceLayoutDirection == .rightToLeft else { return 0 }
        row.layoutIfNeeded()
        return max(row.contentSize.width - row.bounds.width, 0)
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
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            headerSides.leading, headerSides.trailing, headerHeight,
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
        headerHeight.constant = size.header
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
        height.constant = content.size.height
        shelf.show(content)
    }

    private lazy var height: NSLayoutConstraint = {
        let height = shelf.heightAnchor.constraint(equalToConstant: 0)
        height.isActive = true
        return height
    }()

    override func prepareForReuse() {
        super.prepareForReuse()
        shelf.forgetFetches()
    }
}
