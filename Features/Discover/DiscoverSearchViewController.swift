import FlaccyCore
import UIKit

/// What Discover's search finds: artists, the catalogue's albums, and those only Apple's store has.
final class DiscoverSearchViewController: UIViewController, UISearchResultsUpdating {

    private nonisolated enum Part: Hashable {
        case recent
        case artists
        case albums
        case elsewhere
    }

    private nonisolated enum Item: Hashable {
        case recent(String)
        case artist(Int)
        case album(Int)
        case elsewhere(Discover.Album)
    }

    /// How many lines of artists stand over the albums until all of them are asked for.
    private static let artistLines = 3
    private static let margin: CGFloat = 20
    /// How far the first part stands below what the search field and its switch take up.
    private static let head: CGFloat = 8
    private static let gap: CGFloat = 28

    private let model = DiscoverSearchModel()
    private lazy var actions = DiscoverActions(host: self)
    private var collectionView: FoldAwareCollectionView!
    private var source: UICollectionViewDiffableDataSource<Part, Item>!
    /// What was asked when all of its artists were unfolded.
    private var unfolded: String?
    /// How many rows share a line.
    private var columns = 1
    /// Opens a page on the stack the search stands on, growing out of a cover when there is one.
    var onOpen: ((UIViewController, @escaping () -> UIView?) -> Void)?
    /// Puts words in the search field.
    var onAsk: ((String) -> Void)?
    /// What the page says before anything was ever asked; nothing where it lies over a page of its own.
    var prompt: UIContentUnavailableConfiguration?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .flaccyBackground
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in self?.section(index, environment) }
        collectionView = FoldAwareCollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.keyboardDismissMode = .onDrag
        collectionView.contentInsetAdjustmentBehavior = .scrollableAxes
        collectionView.alwaysBounceVertical = true
        collectionView.contentInset.top = Self.head
        collectionView.delegate = self
        view.addSubview(collectionView)
        setContentScrollView(collectionView)
        setupSource()
        model.onChange = { [weak self] in self?.render() }
        NotificationCenter.default.addObserver(self, selector: #selector(drawAgain), name: DiscoverStore.didChange, object: nil)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (page: DiscoverSearchViewController, _) in page.drawAgain() }
        render()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let fresh = Self.columns(in: collectionView.bounds.width)
        guard fresh != columns else { return }
        columns = fresh
        render()
    }

    func updateSearchResults(for searchController: UISearchController) {
        loadViewIfNeeded()
        model.search(searchController.searchBar.text ?? "")
        render()
    }

    /// Dresses every line anew, for an album whose standing changed or names with another number of lines.
    @objc private func drawAgain() {
        var snapshot = source.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        source.apply(snapshot, animatingDifferences: false)
    }

    private func section(_ index: Int, _ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection? {
        guard let part = source.sectionIdentifier(for: index) else { return nil }
        let room = environment.container.effectiveContentSize.width
        let columns = part == .recent ? 1 : Self.columns(in: room)
        let height: NSCollectionLayoutDimension = part == .recent || part == .artists
            ? .estimated(48) : .albums(DiscoverRowView.height(traitCollection), for: traitCollection)
        let insets = NSDirectionalEdgeInsets(top: 4, leading: Self.margin, bottom: 20, trailing: Self.margin)
        let pages = columns == 2 ? collectionView.foldGrid(leading: Self.margin, trailing: Self.margin) { _ in 1 } : nil
        let section = pages.map { NSCollectionLayoutSection.foldGrid($0, spacing: 0, rowSpacing: 0, height: height, insets: insets) }
            ?? rows(columns, in: room, height: height, insets: insets)
        section.boundarySupplementaryItems = [NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(36)),
            elementKind: HomeSectionHeaderView.kind, alignment: .top
        )]
        return section
    }

    private func rows(_ columns: Int, in room: CGFloat, height: NSCollectionLayoutDimension, insets: NSDirectionalEdgeInsets) -> NSCollectionLayoutSection {
        let width = (room - 2 * Self.margin - Self.gap * CGFloat(columns - 1)) / CGFloat(columns)
        let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(width.rounded(.down)), heightDimension: height))
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: height), repeatingSubitem: item, count: columns
        )
        group.interItemSpacing = .fixed(Self.gap)
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = insets
        return section
    }

    private static func columns(in width: CGFloat) -> Int {
        max(Int(width / 380), 1)
    }

    /// The artists that stand over the albums: all of them once asked for, or when there is nothing under them.
    private var artists: [Int] {
        let all = model.found.artists
        let isWhole = unfolded == model.text || model.found.albums.isEmpty
        return isWhole ? all : Array(all.prefix(Self.artistLines * columns))
    }

    private func setupSource() {
        let albumCell = UICollectionView.CellRegistration<DiscoverRowCell, Item> { [weak self] cell, _, item in self?.show(item, in: cell) }
        let wordsCell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, item in self?.show(item, in: cell) }
        source = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, path, item in
            switch item {
            case .recent, .artist: collectionView.dequeueConfiguredReusableCell(using: wordsCell, for: path, item: item)
            case .album, .elsewhere: collectionView.dequeueConfiguredReusableCell(using: albumCell, for: path, item: item)
            }
        }
        let header = UICollectionView.SupplementaryRegistration<HomeSectionHeaderView>(elementKind: HomeSectionHeaderView.kind) { [weak self] header, _, path in
            guard let self, let part = source.sectionIdentifier(for: path.section) else { return }
            switch part {
            case .recent: header.configure(title: String(localized: "Recent"), actionTitle: String(localized: "Clear")) { [weak self] in self?.model.forgetRecent() }
            case .artists:
                let isWhole = artists.count == model.found.artists.count
                header.configure(title: String(localized: "Artists"), actionTitle: isWhole ? nil : String(localized: "Show All")) { [weak self] in self?.unfoldArtists() }
            case .albums: header.configure(title: String(localized: "Albums"))
            case .elsewhere: header.configure(title: String(localized: "More from the iTunes Store"))
            }
        }
        source.supplementaryViewProvider = { collectionView, _, path in collectionView.dequeueConfiguredReusableSupplementary(using: header, for: path) }
    }

    private func render() {
        guard isViewLoaded else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Part, Item>()
        func add(_ part: Part, _ items: [Item]) {
            var seen: Set<Item> = []
            let items = items.filter { seen.insert($0).inserted }
            guard !items.isEmpty else { return }
            snapshot.appendSections([part])
            snapshot.appendItems(items, toSection: part)
        }
        if model.text.isEmpty {
            add(.recent, model.recent.map(Item.recent))
        } else {
            add(.artists, artists.map(Item.artist))
            add(.albums, model.found.albums.map(Item.album))
            add(.elsewhere, model.found.elsewhere.map(Item.elsewhere))
        }
        if snapshot.sectionIdentifiers.contains(.artists) { snapshot.reloadSections([.artists]) }
        source.apply(snapshot, animatingDifferences: false)
        contentUnavailableConfiguration = emptyState(snapshot.numberOfItems == 0)
    }

    private func emptyState(_ isEmpty: Bool) -> UIContentUnavailableConfiguration? {
        guard isEmpty else { return nil }
        if model.text.isEmpty { return prompt }
        return model.isAsking ? nil : .search()
    }

    private func unfoldArtists() {
        unfolded = model.text
        render()
    }

    private func show(_ item: Item, in cell: UICollectionViewListCell) {
        var content = cell.defaultContentConfiguration()
        content.textProperties.numberOfLines = traitCollection.lines(large: 0)
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 0, bottom: 10, trailing: 0)
        switch item {
        case .recent(let words):
            content.text = words
            content.image = UIImage(systemName: "clock")
        case .artist(let place):
            guard let world = model.found.world else { return }
            content.text = world.catalog.artists[place].name
            content.secondaryText = DiscoverCopy.albums(world.albums(of: place).count)
            content.secondaryTextProperties.color = .flaccySecondaryLabel
            content.image = UIImage(systemName: "music.mic")
        case .album, .elsewhere: break
        }
        content.imageProperties.tintColor = .flaccySecondaryLabel
        cell.contentConfiguration = content
        cell.backgroundConfiguration = .clear()
        cell.accessories = [.disclosureIndicator()]
    }

    private func show(_ item: Item, in cell: DiscoverRowCell) {
        let look: DiscoverCardLook
        let album: Discover.Album
        switch item {
        case .album(let place):
            guard let world = model.found.world else { return }
            look = DiscoverCardLook(Discover.Card(album: place), on: nil, in: world, model.person, model.day)
            album = look.album
        case .elsewhere(let found):
            look = DiscoverCardLook(unlisted: found, at: model.standing(of: found))
            album = found
        case .recent, .artist: return
        }
        let row = cell.row
        row.show(look, lead: .nothing)
        row.onOpen = { [weak self, weak row] in self?.open(DiscoverAlbumViewController(album)) { row?.zoomCover } }
        row.onCorner = { [weak self] in self?.actions.press(album, at: look.place) }
        row.menu = { [weak self, weak row] in self?.actions.menu(for: album, from: row) }
    }

    private func open(_ page: UIViewController, from cover: @escaping () -> UIView? = { nil }) {
        model.remember()
        onOpen?(page, cover)
    }
}

extension DiscoverSearchViewController: UICollectionViewDelegate {

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        switch source.itemIdentifier(for: indexPath) {
        case .recent(let words)?:
            onAsk?(words)
            model.search(words)
        case .artist(let place)?: open(DiscoverWallViewController(.artist(place)))
        default: break
        }
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch source.itemIdentifier(for: indexPath) {
        case .recent?, .artist?: true
        default: false
        }
    }
}

/// An album on a line in a collection.
final class DiscoverRowCell: UICollectionViewCell {

    let row = DiscoverRowView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        let foot = row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        foot.priority = .almostRequired
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: contentView.topAnchor), row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor), foot,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        row.reset()
    }
}
