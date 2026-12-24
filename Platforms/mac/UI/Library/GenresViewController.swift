import AppKit
import Combine
import FlaccyCore
import MidgarCore

/// The Library's Genres: a wall of genre tiles, each a mosaic of the genre's
/// biggest albums over its name and size, sorted by name or album count;
/// double-click or Return opens the genre's page.
final class GenresViewController: NSViewController {

    var onOpenGenre: ((String) -> Void)?

    private let viewModel = LibraryViewModel()
    private let scrollView = NSScrollView()
    private let collectionView = TypeSelectCollectionView()
    private let layout = NSCollectionViewFlowLayout()
    private let sortPopUp = NSPopUpButton()
    private let emptyStateView = LibraryEmptyStateView()
    private var dataSource: NSCollectionViewDiffableDataSource<Int, LibraryItem>?
    private var cancellables = Set<AnyCancellable>()

    override func loadView() {
        view = NSView()

        layout.itemSize = NSSize(width: 170, height: 216)
        layout.minimumInteritemSpacing = 22
        layout.minimumLineSpacing = 26
        layout.sectionInset = NSEdgeInsets(top: 16, left: 28, bottom: 24, right: 28)

        collectionView.collectionViewLayout = layout
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = false
        collectionView.backgroundColors = [.clear]
        collectionView.register(GenreGridItem.self, forItemWithIdentifier: GenreGridItem.identifier)
        collectionView.onTypeAhead = { [weak self] prefix in self?.jumpToPrefix(prefix) }
        collectionView.setAccessibilityIdentifier("genres.grid")

        scrollView.documentView = collectionView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.automaticallyAdjustsContentInsets = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        sortPopUp.controlSize = .small
        sortPopUp.font = .systemFont(ofSize: 11.5)
        for sort in LibraryViewModel.GenreSort.allCases {
            sortPopUp.addItem(withTitle: sort.displayName)
            sortPopUp.lastItem?.representedObject = sort.rawValue
        }
        sortPopUp.target = self
        sortPopUp.action = #selector(sortChanged(_:))
        sortPopUp.toolTip = GenreCopy.sortTooltip

        let sortLabel = NSTextField(labelWithString: String(localized: "Sort"))
        sortLabel.font = .systemFont(ofSize: 11)
        sortLabel.textColor = .secondaryLabelColor

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let controls = NSStackView(views: [spacer, sortLabel, sortPopUp])
        controls.orientation = .horizontal
        controls.spacing = 8
        controls.alignment = .centerY
        controls.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(controls)
        view.addSubview(scrollView)

        emptyStateView.translatesAutoresizingMaskIntoConstraints = false
        emptyStateView.isHidden = true
        view.addSubview(emptyStateView)

        NSLayoutConstraint.activate([
            controls.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            controls.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            controls.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),
            controls.heightAnchor.constraint(equalToConstant: 28),

            scrollView.topAnchor.constraint(equalTo: controls.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            emptyStateView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyStateView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyStateView.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
        ])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let dataSource = NSCollectionViewDiffableDataSource<Int, LibraryItem>(
            collectionView: collectionView
        ) { [weak self] collectionView, indexPath, item in
            let cell = collectionView.makeItem(withIdentifier: GenreGridItem.identifier, for: indexPath)
            guard let tile = cell as? GenreGridItem, case .genre(let genre) = item else { return cell }
            tile.configure(genre)
            tile.onOpen = { [weak self] in self?.onOpenGenre?(genre.key) }
            tile.onMenu = { [weak tile] in
                Self.menu(for: genre, anchor: tile?.view)
            }
            return cell
        }
        self.dataSource = dataSource

        selectSortItem(viewModel.genreSort)
        viewModel.snapshotPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] snapshot in self?.apply(snapshot) }
            .store(in: &cancellables)
        NotificationCenter.default.addObserver(
            self, selector: #selector(searchQueryChanged(_:)), name: .flaccySearchQueryChanged, object: nil
        )
        viewModel.switchSegment(to: .genres)
        if !LibrarySearchState.query.isEmpty {
            viewModel.search(query: LibrarySearchState.query)
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func apply(_ snapshot: LibraryViewModel.Snapshot) {
        guard viewModel.currentSegment == .genres else { return }
        dataSource?.apply(snapshot, animatingDifferences: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        switch viewModel.emptyState {
        case .none:
            emptyStateView.isHidden = true
        case .noLibrary:
            emptyStateView.isHidden = OnboardingPanelView.visibility != .hide
            emptyStateView.showNoLibrary()
        case .noGenres:
            emptyStateView.isHidden = false
            emptyStateView.showNoGenres()
        case .noSearchResults(let query):
            emptyStateView.isHidden = false
            emptyStateView.showNoResults(query: query)
        }
        MidgarLog.debug("Genres grid showing \(snapshot.numberOfItems) genres", category: .ui)
    }

    @objc private func sortChanged(_ sender: NSPopUpButton) {
        guard let raw = sender.selectedItem?.representedObject as? String,
              let sort = LibraryViewModel.GenreSort(rawValue: raw) else { return }
        viewModel.setGenreSort(sort)
        collectionView.scroll(.zero)
    }

    @objc private func searchQueryChanged(_ notification: Notification) {
        viewModel.search(query: notification.userInfo?[LibraryNavigator.Key.query] as? String ?? "")
    }

    private func selectSortItem(_ sort: LibraryViewModel.GenreSort) {
        let index = sortPopUp.itemArray.firstIndex { ($0.representedObject as? String) == sort.rawValue }
        if let index { sortPopUp.selectItem(at: index) }
    }

    private func jumpToPrefix(_ prefix: String) {
        guard let dataSource else { return }
        let wanted = SmartText.fold(prefix)
        for (row, item) in dataSource.snapshot().itemIdentifiers.enumerated() {
            guard case .genre(let genre) = item, SmartText.fold(genre.name).hasPrefix(wanted) else { continue }
            let indexPath = IndexPath(item: row, section: 0)
            collectionView.deselectItems(at: collectionView.selectionIndexPaths)
            collectionView.selectItems(at: [indexPath], scrollPosition: .top)
            return
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.isReturn,
           let indexPath = collectionView.selectionIndexPaths.first,
           case .genre(let genre) = dataSource?.itemIdentifier(for: indexPath) {
            onOpenGenre?(genre.key)
            return
        }
        super.keyDown(with: event)
    }

    /// The genre's menu, the artist tile's actions over the whole genre.
    static func menu(for genre: GenreItem, anchor: NSView?) -> NSMenu {
        let tracks = { LibraryGenres.tracks(of: LibraryGenres.genre(key: genre.key, in: Library.shared.albums)?.albums ?? []) }
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: String(localized: "Play All"), systemImage: "play.fill") {
            let queue = tracks()
            guard !queue.isEmpty else { return }
            AudioPlayer.shared.play(queue, startingAt: 0)
        })
        menu.addItem(ClosureMenuItem(title: String(localized: "Shuffle All"), systemImage: "shuffle") {
            let queue = tracks()
            guard !queue.isEmpty else { return }
            AudioPlayer.shared.play(queue.shuffled(), startingAt: 0)
        })
        menu.addItem(ClosureMenuItem(title: String(localized: "Play Next"), systemImage: "text.line.first.and.arrowtriangle.forward") {
            for track in tracks().reversed() { AudioPlayer.shared.insertNext(track) }
            MacToast.show(String(localized: "Playing \u{201C}\(genre.name)\u{201D} next"), style: .success, in: anchor?.window)
        })
        menu.addItem(ClosureMenuItem(title: String(localized: "Add to Queue"), systemImage: "text.append") {
            tracks().forEach { AudioPlayer.shared.addToQueue($0) }
            MacToast.show(String(localized: "Added \u{201C}\(genre.name)\u{201D} to queue"), style: .success, in: anchor?.window)
        })
        return menu
    }
}

/// A genre tile: the mosaic of its biggest albums, its name and its size.
final class GenreGridItem: NSCollectionViewItem {

    static let identifier = NSUserInterfaceItemIdentifier("GenreGridItem")

    var onOpen: (() -> Void)?
    var onMenu: (() -> NSMenu?)?

    private let mosaic = MosaicArtworkView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")

    override func loadView() {
        view = GenreGridItemView(owner: self)
        mosaic.translatesAutoresizingMaskIntoConstraints = false
        mosaic.shapeAsCover(radius: 10)

        nameLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        nameLabel.textColor = MacColors.primaryLabel
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.maximumNumberOfLines = 1

        countLabel.font = .systemFont(ofSize: 11)
        countLabel.textColor = .secondaryLabelColor
        countLabel.lineBreakMode = .byTruncatingTail

        let labels = NSStackView(views: [nameLabel, countLabel])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 1
        labels.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(mosaic)
        view.addSubview(labels)
        NSLayoutConstraint.activate([
            mosaic.topAnchor.constraint(equalTo: view.topAnchor),
            mosaic.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            mosaic.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            mosaic.heightAnchor.constraint(equalTo: mosaic.widthAnchor),
            labels.topAnchor.constraint(equalTo: mosaic.bottomAnchor, constant: 8),
            labels.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 2),
            labels.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -2),
        ])
    }

    func configure(_ genre: GenreItem) {
        nameLabel.stringValue = genre.name
        nameLabel.toolTip = genre.name
        countLabel.stringValue = GenreCopy.size(albums: genre.albumCount, songs: genre.songCount)
        mosaic.configure(albums: genre.covers.map { (title: $0.title, artist: $0.artist) }, fallbackSeed: genre.name)
        view.speak(as: .button, "\(genre.name), \(countLabel.stringValue)")
        view.setAccessibilityIdentifier("genres.tile.\(genre.key)")
    }

    override var isSelected: Bool {
        didSet {
            mosaic.layer?.borderWidth = isSelected ? 2.5 : 0
            mosaic.layer?.borderColor = NSColor.flaccyAccent.cgColor
            view.setAccessibilitySelected(isSelected)
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onOpen = nil
        onMenu = nil
    }

    fileprivate func open() {
        onOpen?()
    }

    fileprivate func contextMenu() -> NSMenu? {
        onMenu?()
    }
}

private final class GenreGridItemView: NSView {

    private weak var owner: GenreGridItem?

    init(owner: GenreGridItem) {
        self.owner = owner
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2 { owner?.open() }
    }

    override func accessibilityPerformPress() -> Bool {
        press { [weak owner] in owner?.open() }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        owner?.contextMenu() ?? super.menu(for: event)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}
