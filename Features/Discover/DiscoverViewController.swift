import FlaccyCore
import MidgarCore
import MidgarUI
import UIKit

/// Discover: the music a person does not have yet. One page of shelves under the day's album, which on a big window becomes
/// a stage with a ranking and a calendar beside it.
final class DiscoverViewController: UIViewController {

    private typealias Source = UICollectionViewDiffableDataSource<[DiscoverPageModel.Block], DiscoverPageModel.Block>

    private let model = DiscoverPageModel()
    private lazy var actions = DiscoverActions(host: self)
    private let backdrop = HomeBackdropView()
    private var collectionView: UICollectionView!
    private var source: Source!
    private var metrics: DiscoverMetrics?
    private var skeleton: DiscoverSkeletonView?
    /// The day's album whose words have been on the page, which is not made to wait for them again.
    private var revealed: String?
    private let shelves = DiscoverShelfMaker()
    private lazy var chips = DiscoverChipsRow()
    private lazy var browseAll = DiscoverBrowseBlock()
    private lazy var sources = DiscoverSourcesBlock()
    /// How often the page has been drawn, by which a shelf knows whether it has shown the last.
    private var turn = 0
    /// How tall the words over each line of shelves are, kept until the page is drawn again.
    private var headers: [[DiscoverPageModel.Block]: CGFloat] = [:]
    private lazy var wantlistButton = barButton(DiscoverCopy.wantlist, FlaccySidebarOutline.wantlist.symbol) { [weak self] in self?.openWantlist() }
    private lazy var browseButton = barButton(DiscoverCopy.browseAll, "square.grid.2x2") { [weak self] in self?.browse() }
    private var barFoot: BarFoot?

    init() {
        super.init(nibName: nil, bundle: nil)
        title = DiscoverCopy.discover
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .flaccyBackground
        navigationItem.largeTitleDisplayMode = .always
        backdrop.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: HomeBackdropView.fadeHeight)
        view.addSubview(backdrop)
        setupCollectionView()
        setupSource()
        setupShelves()
        DiscoverScoreBadge.drawAhead(for: view)
        placeBarButtons()
        setupSearch()
        model.onChange = { [weak self] in self?.render() }
        model.onTodayChange = { [weak self] in self?.redrawToday() }
        for name in [UIApplication.didBecomeActiveNotification, UIApplication.significantTimeChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(comeBack), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(previewChanged), name: PreviewPlayer.didChange, object: nil)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (page: DiscoverViewController, _) in
            page.metrics = nil
            page.view.setNeedsLayout()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        FlaccyLifestream.opened(.discover)
        model.open()
        render()
        if barFoot == nil { barFoot = makeBarFoot() }
        barFoot?.read(showsVerticalBar)
        barFoot?.apply(to: navigationController, on: self)
        placeBarButtons()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        followTheScroll()
        measure()
    }

    @objc private func comeBack() {
        guard viewIfLoaded?.window != nil else { return }
        model.open()
    }

    @objc private func previewChanged() {
        redrawToday()
    }

    /// Works out how big everything is whenever the room for the page changes: a turn, a window made wider, the sidebar.
    private func measure() {
        guard view.bounds.width > 0 else { return }
        let fresh = DiscoverMetrics(
            size: view.bounds.size, safeArea: view.safeAreaInsets, top: view.window?.safeAreaInsets.top ?? 0, fold: view.foldFromLeadingEdge,
            isReversed: view.effectiveUserInterfaceLayoutDirection == .rightToLeft, traits: traitCollection
        )
        guard fresh != metrics else { return }
        metrics = fresh
        skeleton?.show(fresh, traits: traitCollection)
        UIView.performWithoutAnimation {
            render()
            collectionView.collectionViewLayout.invalidateLayout()
        }
    }

    /// Moves the backdrop with the page, and names the page in its bar once the large name has gone under it. A phone held
    /// sideways has no large one, unless its bars stand at the side. An iPad's tabs across the top name the page themselves,
    /// and a name between them would be given a row of its own below, empty until the page is scrolled.
    private func followTheScroll() {
        let scrolled = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        let place = CGRect(x: 0, y: -scrolled, width: view.bounds.width, height: HomeBackdropView.fadeHeight)
        if backdrop.frame != place { backdrop.frame = place }
        backdrop.isHidden = scrolled > HomeBackdropView.fadeHeight
        if (tabBarController as? AppTabBarController)?.padSidebar?.tabsLieAcrossTheTop == true {
            if navigationItem.titleView != nil { navigationItem.titleView = nil }
            return
        }
        let hasLargeName = traitCollection.verticalSizeClass != .compact || showsVerticalBar
        navigationItem.setFittingTitle(DiscoverCopy.discover, visibility: hasLargeName ? min(1, max(0, scrolled / 20)) : 1)
    }

    private func setupCollectionView() {
        collectionView = FoldAwareCollectionView(frame: view.bounds, collectionViewLayout: makeLayout())
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.allowsSelection = false
        collectionView.delegate = self
        collectionView.contentInset.bottom = 24
        collectionView.accessibilityIdentifier = "discover.collection"
        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self] _ in self?.refresh() }, for: .valueChanged)
        collectionView.refreshControl = refresh
        view.addSubview(collectionView)
        setContentScrollView(collectionView)
    }

    private func refresh() {
        model.open(anew: true)
        Task { [weak self] in
            await DiscoverStore.shared.settle()
            self?.collectionView.refreshControl?.endRefreshing()
        }
    }

    private func barButton(_ name: String, _ symbol: String, action: @escaping () -> Void) -> UIBarButtonItem {
        let item = UIBarButtonItem(image: UIImage(systemName: symbol), primaryAction: UIAction { _ in action() })
        item.accessibilityLabel = name
        return item
    }

    /// Two buttons at the top of the page. A bar that runs down a side edge has the Wantlist at its foot, under the thumb,
    /// and only the other one at its top: with nothing there the system would move the foot up into its place.
    private func placeBarButtons() {
        navigationItem.rightBarButtonItems = barFoot?.isVertical == true ? [browseButton] : [wantlistButton, browseButton]
    }

    private func setupSearch() {
        let results = DiscoverSearchViewController()
        let search = UISearchController(searchResultsController: results)
        search.searchResultsUpdater = results
        search.showsSearchResultsController = true
        search.searchBar.placeholder = DiscoverCopy.searchPrompt
        search.delegate = self
        results.onOpen = { [weak self] page, cover in self?.open(page, from: cover) }
        results.onAsk = { [weak search] words in
            search?.searchBar.text = words
            search?.searchBar.resignFirstResponder()
        }
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = true
        if #available(iOS 26.0, *) { navigationItem.preferredSearchBarPlacement = .integratedButton }
        definesPresentationContext = true
    }

    /// Opens what a search found on the page's own stack, with the search still there to go back to.
    private func open(_ page: UIViewController, from cover: @escaping () -> UIView?) {
        if let album = page as? DiscoverAlbumViewController {
            navigationController?.push(album, from: cover)
        } else {
            navigationController?.pushViewController(page, animated: true)
        }
    }

    /// What the page keeps under the thumb while the bars run down a side edge.
    private func makeBarFoot() -> BarFoot {
        let foot = BarFoot([
            BarFoot.item(DiscoverCopy.wantlist, FlaccySidebarOutline.wantlist.symbol, rank: .keep) { [weak self] in self?.openWantlist() },
        ])
        foot.watch(self) { [weak self] in
            self?.placeBarButtons()
            self?.view.setNeedsLayout()
        }
        return foot
    }

    private func openWantlist() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        navigationController?.pushViewController(WantlistViewController(), animated: true)
    }

    private func browse() {
        actions.open(.everything)
    }

    private func render() {
        guard isViewLoaded, let metrics else { return }
        showState()
        guard model.state == .ready else { return }
        turn += 1
        headers = [:]
        let shown = Set(source.snapshot().itemIdentifiers)
        var snapshot = NSDiffableDataSourceSnapshot<[DiscoverPageModel.Block], DiscoverPageModel.Block>()
        let lines = model.lines(on: metrics.front)
        for line in lines {
            snapshot.appendSections([line])
            snapshot.appendItems(line, toSection: line)
        }
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter(shown.contains))
        source.apply(snapshot, animatingDifferences: !shown.isEmpty && view.window != nil && !UIAccessibility.isReduceMotionEnabled)
        shelves.prepare([
            { [weak self] in self.map { $0.makeReady($0.shownChips()) } },
            { [weak self] in self.map { page in page.model.edition.map { page.makeReady(page.shownBrowse($0)) } } },
            { [weak self] in self.map { $0.makeReady($0.sources) } },
        ])
        shelves.make(lines.joined().compactMap { if case .shelf(let kind) = $0 { kind } else { nil } })
    }

    private func shownChips() -> DiscoverChipsRow {
        chips.show(model.page.families, chosen: model.family)
        chips.onChoose = { [weak self] in self?.narrow(to: $0) }
        return chips
    }

    private func shownBrowse(_ edition: DiscoverEdition) -> DiscoverBrowseBlock {
        browseAll.show(edition.world.count(in: model.family))
        browseAll.onPress = { [weak self] in self?.browse() }
        return browseAll
    }

    /// Lays a block out that nobody has scrolled to yet, and works out how tall it is.
    private func makeReady(_ block: DiscoverKeptBlock) {
        guard let metrics, block.superview == nil else { return }
        let width = collectionView.bounds.width - metrics.leading - metrics.trailing
        block.frame = CGRect(x: 0, y: 0, width: width, height: block is DiscoverChipsRow ? DiscoverChipsRow.height : block.height(in: width))
        shelves.lay(block)
    }

    /// Has the shelves further down made while the page is read, and shows each what it shows now.
    private func setupShelves() {
        shelves.delegate = actions
        shelves.work(on: view)
        shelves.content = { [weak self] kind in
            guard let self, let metrics, let edition = model.edition, let shelf = model.shelf(kind),
                  let line = source.snapshot().sectionIdentifiers.first(where: { $0.contains(.shelf(kind)) }), let place = line.firstIndex(of: .shelf(kind))
            else { return nil }
            return (content(of: shelf, edition, metrics, at: place, on: line), metrics.lane(place, of: line.count).width)
        }
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        shelves.letGo()
    }

    /// Puts the shape of the page up while its first files are on their way, or says why there is nothing.
    private func showState() {
        switch model.state {
        case .ready:
            contentUnavailableConfiguration = nil
            skeleton?.dismiss()
            skeleton = nil
        case .reading:
            contentUnavailableConfiguration = nil
            guard skeleton == nil, let metrics else { return }
            let shape = DiscoverSkeletonView(frame: view.bounds)
            shape.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(shape)
            shape.show(metrics, traits: traitCollection)
            shape.appear()
            skeleton = shape
        case .failed(let failure):
            skeleton?.dismiss()
            skeleton = nil
            contentUnavailableConfiguration = explanation(of: failure)
        }
    }

    private func explanation(of failure: DiscoverClient.Failure) -> UIContentUnavailableConfiguration {
        let words = DiscoverPageModel.words(for: failure)
        var configuration = UIContentUnavailableConfiguration.empty()
        configuration.image = UIImage(systemName: failure == .unreachable ? "wifi.slash" : "exclamationmark.icloud")
        configuration.text = words.title
        configuration.secondaryText = words.detail
        configuration.button = .bordered()
        configuration.button.title = String(localized: "Try Again")
        configuration.buttonProperties.primaryAction = UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.model.open(anew: true)
            self?.render()
        }
        return configuration
    }

    private func redrawToday() {
        var snapshot = source.snapshot()
        guard snapshot.itemIdentifiers.contains(.today) else { return }
        snapshot.reconfigureItems([.today])
        source.apply(snapshot, animatingDifferences: false)
    }

    private func narrow(to family: Discover.Family?) {
        shelves.rewind()
        actions.family = family
        model.narrow(to: family)
    }

    #if DEBUG
    /// The page's list, for an exercise to scroll.
    var demoList: UICollectionView { collectionView }

    /// Whether the songs of today's album have been read, so there is something to hear.
    var demoCanHearToday: Bool { model.today?.clips.isEmpty == false }

    /// Plays today's album as its card's button does.
    func demoHearToday() {
        model.today?.togglePreviews()
    }

    /// Puts a chip on, for a capture.
    func demoNarrow(to family: Discover.Family?) {
        narrow(to: family)
    }

    /// Puts words in the search field as if they had been typed, for a capture.
    func demoSearch(_ words: String) {
        navigationItem.searchController?.isActive = true
        navigationItem.searchController?.searchBar.text = words
    }
    #endif
}

/// The page's large title gives its room to what a search finds, which would otherwise begin a title's height below the field.
extension DiscoverViewController: UISearchControllerDelegate {

    func willPresentSearchController(_ searchController: UISearchController) {
        navigationItem.largeTitleDisplayMode = .never
    }

    func willDismissSearchController(_ searchController: UISearchController) {
        navigationItem.largeTitleDisplayMode = .always
    }
}

extension DiscoverViewController: UICollectionViewDelegate {

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        followTheScroll()
    }
}

private extension DiscoverViewController {

    func makeLayout() -> UICollectionViewLayout {
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        configuration.contentInsetsReference = .none
        return UICollectionViewCompositionalLayout(sectionProvider: { [weak self] index, _ in
            guard let self, let metrics, let line = source.sectionIdentifier(for: index) else { return nil }
            return section(for: line, metrics)
        }, configuration: configuration)
    }

    func section(for line: [DiscoverPageModel.Block], _ metrics: DiscoverMetrics) -> NSCollectionLayoutSection {
        let height = height(of: line, metrics)
        let items = line.indices.map { place in
            let width: NSCollectionLayoutDimension = line.count == 1 ? .fractionalWidth(1) : .absolute(metrics.lane(place, of: line.count).width)
            return NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: width, heightDimension: height))
        }
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: height), subitems: items
        )
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets.bottom = Self.gap(under: line[0])
        return section
    }

    private func todayHeight(_ metrics: DiscoverMetrics) -> CGFloat {
        metrics.todayHeight(of: model.today?.album.title ?? "", traits: traitCollection)
    }

    func height(of line: [DiscoverPageModel.Block], _ metrics: DiscoverMetrics) -> NSCollectionLayoutDimension {
        switch line[0] {
        case .waiting, .today: .absolute(todayHeight(metrics))
        case .chips: .absolute(DiscoverChipsRow.height)
        case .shelf:
            .absolute(line.map { block in
                if case .shelf(let kind) = block { metrics.height(ofShelf: kind, under: headerHeight(of: line, metrics)) } else { 0 }
            }.max() ?? 0)
        case .notice, .locked, .unknown, .browse, .sources: .estimated(120)
        }
    }

    /// How tall the words over the shelves of a line are. The ones that need most set it for all, so the rows stand level.
    func headerHeight(of line: [DiscoverPageModel.Block], _ metrics: DiscoverMetrics) -> CGFloat {
        guard let edition = model.edition else { return metrics.header }
        if let known = headers[line] { return known }
        let height = line.enumerated().map { place, block in
            guard case .shelf(let kind) = block else { return metrics.header }
            let lane = metrics.lane(place, of: line.count)
            return DiscoverShelfHeader.height(
                title: DiscoverCopy.title(of: kind, in: edition.world), subtitle: DiscoverCopy.subtitle(of: kind, country: edition.country),
                hasButton: !kind.holdsDoors, width: lane.width - lane.leading - lane.trailing, traits: traitCollection
            )
        }.max() ?? metrics.header
        headers[line] = height
        return height
    }

    static func gap(under block: DiscoverPageModel.Block) -> CGFloat {
        switch block {
        case .notice: 10
        case .waiting, .today: 20
        case .chips: 24
        case .browse: 24
        case .shelf, .locked, .unknown: 30
        case .sources: 8
        }
    }

    func setupSource() {
        collectionView.register(DiscoverStageCell.self, forCellWithReuseIdentifier: DiscoverStageCell.reuseID)
        collectionView.register(DiscoverWaitingCell.self, forCellWithReuseIdentifier: DiscoverWaitingCell.reuseID)
        collectionView.register(DiscoverNoticeCell.self, forCellWithReuseIdentifier: DiscoverNoticeCell.reuseID)
        collectionView.register(DiscoverPromptCell.self, forCellWithReuseIdentifier: DiscoverPromptCell.reuseID)
        collectionView.register(DiscoverShelfPlace.self, forCellWithReuseIdentifier: DiscoverShelfPlace.reuseID)
        for id in DiscoverKeptCell.ReuseID.allCases { collectionView.register(DiscoverKeptCell.self, forCellWithReuseIdentifier: id.rawValue) }
        source = Source(collectionView: collectionView) { [weak self] collectionView, path, block in
            self?.cell(for: block, at: path, in: collectionView) ?? UICollectionViewCell()
        }
    }

    func cell(for block: DiscoverPageModel.Block, at path: IndexPath, in collectionView: UICollectionView) -> UICollectionViewCell? {
        func dequeue<Cell: UICollectionViewCell>(_ id: String) -> Cell {
            collectionView.dequeueReusableCell(withReuseIdentifier: id, for: path) as! Cell
        }
        guard let metrics, let edition = model.edition else { return nil }
        switch block {
        case .notice:
            let cell: DiscoverNoticeCell = dequeue(DiscoverNoticeCell.reuseID)
            cell.show(model.notice ?? "", metrics)
            cell.onRetry = { [weak self] in self?.model.open(anew: true) }
            return cell
        case .waiting:
            let cell: DiscoverWaitingCell = dequeue(DiscoverWaitingCell.reuseID)
            cell.show(metrics)
            return cell
        case .today:
            guard let album = model.today?.album, let words = model.todaysWords else { return nil }
            let cell: DiscoverStageCell = dequeue(DiscoverStageCell.reuseID)
            show(album, words, edition, metrics, in: cell)
            return cell
        case .chips:
            let cell: DiscoverKeptCell = dequeue(DiscoverKeptCell.ReuseID.chips.rawValue)
            cell.hold(shownChips(), metrics)
            return cell
        case .locked, .unknown:
            let cell: DiscoverPromptCell = dequeue(DiscoverPromptCell.reuseID)
            cell.show(block == .locked ? model.lockedPrompt : model.unknownPrompt, metrics)
            cell.onPress = { [weak self] in block == .locked ? self?.showPlans() : self?.addMusic() }
            return cell
        case .shelf(let kind):
            guard let shelf = model.shelf(kind) else { return nil }
            let cell: DiscoverShelfPlace = dequeue(DiscoverShelfPlace.reuseID)
            let line = source.sectionIdentifier(for: path.section) ?? [block]
            let made = shelves.shelf(kind)
            made.show(content(of: shelf, edition, metrics, at: path.item, on: line))
            cell.hold(made, isShared: line.count > 1)
            return cell
        case .browse:
            let cell: DiscoverKeptCell = dequeue(DiscoverKeptCell.ReuseID.browse.rawValue)
            cell.hold(shownBrowse(edition), metrics)
            return cell
        case .sources:
            let cell: DiscoverKeptCell = dequeue(DiscoverKeptCell.ReuseID.sources.rawValue)
            cell.hold(sources, metrics)
            return cell
        }
    }

    /// What a shelf shows at its `place` on a line.
    func content(of shelf: Discover.Shelf, _ edition: DiscoverEdition, _ metrics: DiscoverMetrics, at place: Int, on line: [DiscoverPageModel.Block]) -> DiscoverShelfView.Content {
        let hasDoors = shelf.kind.holdsDoors
        let lane = metrics.lane(place, of: line.count)
        return DiscoverShelfView.Content(
            title: DiscoverCopy.title(of: shelf.kind, in: edition.world), subtitle: DiscoverCopy.subtitle(of: shelf.kind, country: edition.country),
            cards: shelf.cards, doors: shelf.doors, kind: shelf.kind, wall: hasDoors ? nil : .shelf(shelf.kind),
            world: edition.world, person: model.person, day: model.day,
            size: DiscoverShelfView.Size(
                cover: metrics.cover, between: metrics.between, card: hasDoors ? metrics.door : metrics.card, header: headerHeight(of: line, metrics),
                leading: lane.leading, trailing: lane.trailing
            ),
            turn: turn
        )
    }

    func show(_ album: Discover.Album, _ words: DiscoverTodayWords, _ edition: DiscoverEdition, _ metrics: DiscoverMetrics, in cell: DiscoverStageCell) {
        cell.delegate = actions
        let card = cell.show(DiscoverStageCell.Content(
            album: album, words: words, beside: model.stage(on: metrics.front), world: edition.world, person: model.person, day: model.day,
            metrics: metrics, height: todayHeight(metrics), isAwaited: revealed != album.id, isComplete: model.today?.isReading != true
        ))
        card.onReveal = { [weak self] in self?.revealed = album.id }
        card.onOpen = { [weak self, weak cell] in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.actions.open(album) { cell?.today?.zoomCover }
        }
        card.menu = { [weak self, weak card] in self?.actions.menu(for: album, from: card) }
        card.onMain = { [weak self] in self?.actions.press(album, at: words.place) }
        card.onGet = { [weak self] button in self?.actions.get(album, from: button) }
        card.onPreview = { [weak self] in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.model.today?.togglePreviews()
        }
        card.onPicture = { [weak self] picture in self?.backdrop.show(picture, key: "discover \(album.id)") }
    }

    func showPlans() {
        PaywallViewController.presentSheet(from: self, placement: .feature)
    }

    func addMusic() {
        guard let library = (tabBarController as? AppTabBarController)?.library else { return }
        library.performWhenVisible { library.importTapped() }
    }
}
