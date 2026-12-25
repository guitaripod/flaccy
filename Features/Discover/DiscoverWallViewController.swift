import FlaccyCore
import UIKit

/// A wall of albums: a shelf in full, a prize's winners, a decade, everything by an artist, or everything there is. Its
/// filters stand in a column of their own where there is room and behind a button where there is not.
final class DiscoverWallViewController: UIViewController {

    private static let gapBetweenRows: CGFloat = 22
    /// The largest wall whose changes are worked out cover by cover.
    private static let mostMoved = 2000

    private let model: DiscoverWallModel
    private lazy var actions = DiscoverActions(host: self)
    private var collectionView: FoldAwareCollectionView!
    private var grid: Discover.Grid?
    /// How the covers stand on both sides of an iPhone Duo's fold.
    private var pages: AdaptiveLayout.FoldGrid?
    private var filters: DiscoverFiltersView?
    /// The albums on the wall, as the collection view was last told of them.
    private var cards: [Discover.Card] = []
    /// What the words over the wall were when its layout was worked out.
    private var said = ""
    private let spinner = UIActivityIndicatorView(style: .medium)

    init(_ wall: DiscoverWall, family: Discover.Family? = nil) {
        model = DiscoverWallModel(wall, family: family)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .flaccyBackground
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.setFittingTitle(model.title)
        setupCollectionView()
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)
        NSLayoutConstraint.activate([spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor), spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor)])
        actions.family = model.filter.family
        model.onChange = { [weak self] in self?.render() }
        render()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let room = view.bounds.inset(by: view.safeAreaInsets)
        let fresh = Discover.Grid(width: room.width)
        let pages = collectionView.foldGrid(leading: fresh.margin, trailing: fresh.margin) { Discover.Grid(within: $0).columns }
        guard room.width > 0, fresh != grid || pages != self.pages else { return }
        (grid, self.pages) = (fresh, pages)
        placeFilters(fresh)
        collectionView.collectionViewLayout.invalidateLayout()
        redraw()
    }

    private func setupCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [weak self] _, environment in self?.section(environment) }
        collectionView = FoldAwareCollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.allowsFocus = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.accessibilityIdentifier = "discover.wall"
        view.addSubview(collectionView)
        setContentScrollView(collectionView)
        collectionView.register(DiscoverCardCell.self, forCellWithReuseIdentifier: DiscoverCardCell.reuseID)
        collectionView.register(DiscoverWallHeader.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: DiscoverWallHeader.reuseID)
    }

    private var subtitle: String {
        let detail = model.kind.map { DiscoverCopy.subtitle(of: $0, country: DiscoverStore.shared.edition?.country ?? "") }
        return [detail, model.summary].compactMap(\.self).joined(separator: "\n")
    }

    private func section(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection? {
        guard let grid else { return nil }
        let height = NSCollectionLayoutDimension.albums(DiscoverCardView.height(side: cover, traits: traitCollection), for: traitCollection)
        let section = pages.map { pages in
            NSCollectionLayoutSection.foldGrid(
                pages, spacing: grid.gap, rowSpacing: Self.gapBetweenRows, height: height,
                insets: NSDirectionalEdgeInsets(top: 4, leading: grid.margin, bottom: 32, trailing: grid.margin)
            )
        } ?? rows(of: grid, height: height)
        section.boundarySupplementaryItems = [NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(headerHeight(environment, grid))),
            elementKind: UICollectionView.elementKindSectionHeader, alignment: .top
        )]
        return section
    }

    /// How tall the words over the wall are. They are measured here, since a part that sizes itself has every row of the wall
    /// worked out, and all albums make 17,599 of them.
    private func headerHeight(_ environment: NSCollectionLayoutEnvironment, _ grid: Discover.Grid) -> CGFloat {
        let aside = grid.filters > 0 ? grid.filters + 32 : 0
        let covered = pages == nil ? view.safeAreaInsets.left + view.safeAreaInsets.right : 0
        return DiscoverWallHeader.height(subtitle, in: environment.container.effectiveContentSize.width - 2 * grid.margin - aside - covered)
    }

    /// How wide a cover is: as the grid has it, or as both pages beside a fold have room for.
    private var cover: CGFloat {
        guard let grid else { return 0 }
        return pages.map { $0.tileWidth(spacing: grid.gap) } ?? CGFloat(grid.cover)
    }

    private func rows(of grid: Discover.Grid, height: NSCollectionLayoutDimension) -> NSCollectionLayoutSection {
        let isReversed = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(grid.cover), heightDimension: height))
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: height), subitems: Array(repeating: item, count: grid.columns)
        )
        group.interItemSpacing = .fixed(grid.gap)
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = Self.gapBetweenRows
        section.contentInsetsReference = .none
        let aside = grid.filters > 0 ? grid.filters + 32 : 0
        section.contentInsets = NSDirectionalEdgeInsets(
            top: 4, leading: grid.margin + aside + (isReversed ? view.safeAreaInsets.right : view.safeAreaInsets.left), bottom: 32,
            trailing: max(grid.margin + (isReversed ? view.safeAreaInsets.left : view.safeAreaInsets.right) - 1, 0)
        )
        return section
    }

    /// Gives the filters their column, or puts them behind a button in the bar.
    private func placeFilters(_ grid: Discover.Grid) {
        guard grid.filters > 0 else {
            filters?.removeFromSuperview()
            filters = nil
            showFilterButton()
            return
        }
        navigationItem.rightBarButtonItems = [sortButton()] + artistButton()
        guard filters == nil else { return }
        let column = DiscoverFiltersView()
        column.onChoose = { [weak self] in self?.choose($0) }
        column.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(column)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: guide.topAnchor), column.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            column.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: grid.margin), column.widthAnchor.constraint(equalToConstant: grid.filters),
        ])
        filters = column
        column.show(model)
    }

    private func showFilterButton() {
        let count = model.filter.count
        let filter = UIBarButtonItem(
            image: UIImage(systemName: count > 0 ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"),
            primaryAction: UIAction { [weak self] _ in self?.showFilterSheet() }
        )
        filter.accessibilityLabel = String(localized: "Filters")
        filter.accessibilityValue = count > 0 ? count.formatted() : nil
        navigationItem.rightBarButtonItems = [filter, sortButton()] + artistButton()
    }

    /// The way from the wall of an artist to their page.
    private func artistButton() -> [UIBarButtonItem] {
        guard case .artist(let place) = model.wall, let artist = model.world?.catalog.artists[place] else { return [] }
        let item = UIBarButtonItem(image: UIImage(systemName: "music.mic"), primaryAction: UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.navigationController?.pushViewController(ArtistDetailViewController(artist: artist.name, mbid: artist.id.isEmpty ? nil : artist.id), animated: true)
        })
        item.accessibilityLabel = String(localized: "Go to Artist")
        return [item]
    }

    private func sortButton() -> UIBarButtonItem {
        let actions = Discover.Sort.allCases.map { sort in
            UIAction(title: DiscoverCopy.sort(sort), state: sort == model.sort ? .on : .off) { [weak self] _ in
                UISelectionFeedbackGenerator().selectionChanged()
                self?.model.choose(sort)
            }
        }
        let item = UIBarButtonItem(image: UIImage(systemName: "arrow.up.arrow.down"), menu: UIMenu(title: String(localized: "Sort By"), options: .singleSelection, children: actions))
        item.accessibilityLabel = String(localized: "Sort By")
        return item
    }

    func showFilterSheet() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let sheet = DiscoverFiltersViewController(model)
        sheet.onChoose = { [weak self] in self?.choose($0) }
        let navigation = UINavigationController(rootViewController: sheet)
        navigation.sheetPresentationController?.opensAtHalf()
        navigation.sheetPresentationController?.prefersGrabberVisible = true
        present(navigation, animated: true)
    }

    private func choose(_ filter: Discover.Filter) {
        UISelectionFeedbackGenerator().selectionChanged()
        actions.family = filter.family
        model.choose(filter)
    }

    private func render() {
        navigationItem.setFittingTitle(model.title)
        if model.isHung { spinner.stopAnimating() } else { spinner.startAnimating() }
        hang(model.cards)
        redrawHeader()
        filters?.show(model)
        if let grid { placeFilters(grid) }
        showEmptiness()
        (presentedViewController as? UINavigationController)?.viewControllers.compactMap { $0 as? DiscoverFiltersViewController }.first?.render()
    }

    /// Hangs `fresh` in place of what hangs now. A small change moves the covers it is about; the whole catalogue, whose tens
    /// of thousands of albums would hold the page up to compare, is simply hung anew.
    private func hang(_ fresh: [Discover.Card]) {
        let (old, new) = (cards.map(\.album), fresh.map(\.album))
        guard old != new else {
            cards = fresh
            return redraw()
        }
        let isSmall = max(old.count, new.count) < Self.mostMoved && abs(old.count - new.count) < 400
        guard isSmall, !old.isEmpty, view.window != nil, !UIAccessibility.isReduceMotionEnabled else {
            cards = fresh
            return collectionView.reloadData()
        }
        let moves = new.difference(from: old).inferringMoves()
        collectionView.performBatchUpdates {
            cards = fresh
            for move in moves {
                switch move {
                case .remove(let place, _, nil): collectionView.deleteItems(at: [IndexPath(item: place, section: 0)])
                case .insert(let place, _, let from?): collectionView.moveItem(at: IndexPath(item: from, section: 0), to: IndexPath(item: place, section: 0))
                case .insert(let place, _, nil): collectionView.insertItems(at: [IndexPath(item: place, section: 0)])
                case .remove: break
                }
            }
        }
        redraw()
    }

    /// Says anew what hangs here, in as many lines as that takes.
    private func redrawHeader() {
        if subtitle != said {
            said = subtitle
            collectionView.collectionViewLayout.invalidateLayout()
        }
        let path = IndexPath(item: 0, section: 0)
        (collectionView.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: path) as? DiscoverWallHeader)?.show(subtitle)
    }

    /// Shows the covers on screen again as they stand now.
    private func redraw() {
        for path in collectionView.indexPathsForVisibleItems {
            (collectionView.cellForItem(at: path) as? DiscoverCardCell).map { show(at: path, in: $0) }
        }
    }

    private func album(at path: IndexPath) -> Int? {
        cards.indices.contains(path.item) ? cards[path.item].album : nil
    }

    /// Says that the filters leave nothing, with the way out.
    private func showEmptiness() {
        guard model.isHung, model.cards.isEmpty else { return contentUnavailableConfiguration = nil }
        var configuration = UIContentUnavailableConfiguration.empty()
        configuration.image = UIImage(systemName: "line.3.horizontal.decrease.circle")
        configuration.text = String(localized: "No Album Fits These Filters")
        configuration.button = .bordered()
        configuration.button.title = String(localized: "Clear Filters")
        configuration.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.choose(Discover.Filter()) }
        contentUnavailableConfiguration = configuration
    }

    private func show(at path: IndexPath, in cell: DiscoverCardCell) {
        guard let world = model.world, grid != nil, cards.indices.contains(path.item) else { return }
        let card = cards[path.item]
        cell.card.show(DiscoverCardLook(card, on: model.kind, in: world, model.person, model.day), side: cover)
        cell.card.onCorner = { [weak self] in self?.actions.pressCorner(of: card.album) }
    }
}

extension DiscoverWallViewController: UICollectionViewDataSource {

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { cards.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: DiscoverCardCell.reuseID, for: indexPath) as! DiscoverCardCell
        show(at: indexPath, in: cell)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: DiscoverWallHeader.reuseID, for: indexPath) as! DiscoverWallHeader
        header.show(subtitle)
        return header
    }
}

extension DiscoverWallViewController: UICollectionViewDelegate, UICollectionViewDataSourcePrefetching {

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let album = album(at: indexPath) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        actions.open(album) { [weak self] in
            self.flatMap { wall in wall.collectionView.zoomCover(at: wall.cards.firstIndex { $0.album == album }.map { IndexPath(item: $0, section: 0) }) }
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let path = indexPaths.first, let album = album(at: path), let cell = collectionView.cellForItem(at: path) else { return nil }
        return UIContextMenuConfiguration(identifier: path as NSIndexPath, previewProvider: nil) { [weak self] _ in self?.actions.menu(for: album, from: cell) }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfiguration configuration: UIContextMenuConfiguration, highlightPreviewForItemAt indexPath: IndexPath) -> UITargetedPreview? {
        collectionView.zoomCover(at: indexPath).map { UITargetedPreview(view: $0) }
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        guard let world = model.world, grid != nil else { return }
        let pixels = Int((cover * max(traitCollection.displayScale, 1)).rounded(.up))
        for album in indexPaths.compactMap(album(at:)) {
            let art = world.album(album).art
            Task { _ = await DiscoverCovers.shared.cover(art, pixels: pixels) }
        }
    }
}

/// What the wall is and how many albums hang on it.
final class DiscoverWallHeader: UICollectionReusableView {

    static let reuseID = "DiscoverWallHeader"
    private let label = UILabel()
    private static let gaps = (over: CGFloat(4), under: CGFloat(14))
    private static var font: UIFont { .scaled(.subheadline, size: 15, weight: .regular, maxSize: 23) }

    /// How tall it is around `words` in `width`.
    static func height(_ words: String, in width: CGFloat) -> CGFloat {
        let room = CGSize(width: max(width, 1), height: .greatestFiniteMagnitude)
        let size = (words as NSString).boundingRect(with: room, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil).size
        return (max(size.height, font.lineHeight).rounded(.up) + gaps.over + gaps.under).rounded(.up)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = Self.font
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .flaccySecondaryLabel
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: Self.gaps.over), label.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -Self.gaps.under),
            label.leadingAnchor.constraint(equalTo: leadingAnchor), label.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ words: String) {
        label.text = words
    }
}
