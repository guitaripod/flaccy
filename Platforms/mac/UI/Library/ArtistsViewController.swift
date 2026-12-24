import AppKit
import MidgarCore
import Combine

/// Artist wall: circular artist photos (resolved through the shared image
/// chain, with album art then gradient fallbacks), album counts, click to
/// drill into the artist detail.
final class ArtistsViewController: NSViewController {

    var onOpenArtist: ((String) -> Void)?

    private let viewModel = LibraryViewModel()
    private let scrollView = NSScrollView()
    private let collectionView = TypeSelectCollectionView()
    private let layout = NSCollectionViewFlowLayout()
    private let sortPopUp = NSPopUpButton()
    private let emptyStateView = LibraryEmptyStateView()
    private var dataSource: NSCollectionViewDiffableDataSource<Int, LibraryItem>?
    private var cancellables = Set<AnyCancellable>()
    private var albumsByArtistKey: [String: [Album]]?

    /// What the library holds by an artist: their own records and their songs on everyone else's, which is what the tile
    /// counts and its menu plays. Found through a lazily built key→albums index (rebuilt on library changes) instead of a
    /// per-cell linear scan over the whole library.
    ///
    /// The index holds performances as well as credits: a composer on a Various Artists soundtrack is credited with no
    /// album at all, and an index of credits alone would give their cell no artwork and their menu no songs.
    private func holdings(of name: String) -> ArtistPageLibrary {
        if albumsByArtistKey == nil {
            var index = [String: [Album]]()
            for album in Library.shared.albums {
                for key in ArtistNames.keys(on: album) { index[key, default: []].append(album) }
            }
            albumsByArtistKey = index
        }
        return ArtistPageLibrary(artist: name, among: albumsByArtistKey?[ArtistNames.key(name)] ?? [])
    }

    override func loadView() {
        view = NSView()

        layout.itemSize = NSSize(width: 150, height: 196)
        layout.minimumInteritemSpacing = 22
        layout.minimumLineSpacing = 26
        layout.sectionInset = NSEdgeInsets(top: 16, left: 28, bottom: 24, right: 28)

        collectionView.collectionViewLayout = layout
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = true
        collectionView.backgroundColors = [.clear]
        collectionView.register(
            ArtistGridItem.self, forItemWithIdentifier: ArtistGridItem.identifier
        )
        collectionView.onTypeAhead = { [weak self] prefix in
            self?.jumpToPrefix(prefix)
        }

        scrollView.documentView = collectionView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.automaticallyAdjustsContentInsets = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        sortPopUp.controlSize = .small
        sortPopUp.font = .systemFont(ofSize: 11.5)
        for sort in LibraryViewModel.ArtistSort.allCases {
            sortPopUp.addItem(withTitle: sort.displayName)
            sortPopUp.lastItem?.representedObject = sort.rawValue
        }
        sortPopUp.target = self
        sortPopUp.action = #selector(sortChanged(_:))
        sortPopUp.toolTip = String(localized: "Sort artists")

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
        ])
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        let dataSource = NSCollectionViewDiffableDataSource<Int, LibraryItem>(
            collectionView: collectionView
        ) { [weak self] collectionView, indexPath, item in
            let cell = collectionView.makeItem(
                withIdentifier: ArtistGridItem.identifier, for: indexPath
            )
            guard let gridItem = cell as? ArtistGridItem,
                  case .artist(let artist) = item else { return cell }
            guard let self else { return cell }
            let holdings = self.holdings(of: artist.name)
            gridItem.configure(name: artist.name, line: ArtistPageCopy.tileLine(holdings), cover: self.viewModel.firstAlbum(forArtist: artist.name))
            gridItem.onOpen = { [weak self] in self?.onOpenArtist?(artist.name) }
            gridItem.onMenu = { [weak self, weak gridItem] in
                guard let self else { return nil }
                let selected = self.collectionView.selectionIndexPaths
                if selected.count > 1,
                   let indexPath = self.dataSource?.indexPath(for: item),
                   selected.contains(indexPath) {
                    return self.bulkArtistMenu(for: self.selectedArtistNames())
                }
                return Self.artistMenu(name: artist.name, tracks: holdings.owned, anchor: gridItem?.view)
            }
            return cell
        }
        self.dataSource = dataSource

        selectSortItem(viewModel.artistSort)
        viewModel.snapshotPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] snapshot in
                self?.apply(snapshot)
            }
            .store(in: &cancellables)

        NotificationCenter.default.addObserver(
            self, selector: #selector(searchQueryChanged(_:)), name: .flaccySearchQueryChanged, object: nil
        )

        NotificationCenter.default.addObserver(
            self, selector: #selector(libraryDidUpdate), name: Library.didUpdateNotification, object: nil
        )

        viewModel.switchSegment(to: .artists)
        if !LibrarySearchState.query.isEmpty {
            viewModel.search(query: LibrarySearchState.query)
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func apply(_ snapshot: LibraryViewModel.Snapshot) {
        guard viewModel.currentSegment == .artists else { return }
        dataSource?.apply(
            snapshot,
            animatingDifferences: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        )
        switch viewModel.emptyState {
        case .none, .noGenres:
            emptyStateView.isHidden = true
        case .noLibrary:
            emptyStateView.isHidden = OnboardingPanelView.visibility != .hide
            emptyStateView.showNoLibrary()
        case .noSearchResults(let query):
            emptyStateView.isHidden = false
            emptyStateView.showNoResults(query: query)
        }
        MidgarLog.debug("Artists grid showing \(snapshot.numberOfItems) artists", category: .ui)
    }

    @objc private func sortChanged(_ sender: NSPopUpButton) {
        guard let raw = sender.selectedItem?.representedObject as? String,
              let sort = LibraryViewModel.ArtistSort(rawValue: raw) else { return }
        viewModel.setArtistSort(sort)
        collectionView.scroll(.zero)
    }

    @objc private func libraryDidUpdate() {
        albumsByArtistKey = nil
    }

    @objc private func searchQueryChanged(_ notification: Notification) {
        viewModel.search(query: notification.userInfo?[LibraryNavigator.Key.query] as? String ?? "")
    }

    private func selectSortItem(_ sort: LibraryViewModel.ArtistSort) {
        let index = sortPopUp.itemArray.firstIndex { ($0.representedObject as? String) == sort.rawValue }
        if let index { sortPopUp.selectItem(at: index) }
    }

    private func jumpToPrefix(_ prefix: String) {
        guard let dataSource else { return }
        let snapshot = dataSource.snapshot()
        for (row, item) in snapshot.itemIdentifiers.enumerated() {
            guard case .artist(let artist) = item else { continue }
            if SmartText.fold(artist.name).hasPrefix(SmartText.fold(prefix)) {
                let indexPath = IndexPath(item: row, section: 0)
                collectionView.deselectItems(at: collectionView.selectionIndexPaths)
                collectionView.selectItems(at: [indexPath], scrollPosition: .top)
                return
            }
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.isReturn,
           let indexPath = collectionView.selectionIndexPaths.first,
           let item = dataSource?.itemIdentifier(for: indexPath),
           case .artist(let artist) = item {
            onOpenArtist?(artist.name)
            return
        }
        super.keyDown(with: event)
    }

    private func selectedArtistNames() -> [String] {
        guard let dataSource else { return [] }
        return collectionView.selectionIndexPaths.sorted().compactMap { indexPath in
            if case .artist(let artist) = dataSource.itemIdentifier(for: indexPath) { return artist.name }
            return nil
        }
    }

    private func bulkArtistMenu(for names: [String]) -> NSMenu {
        let tracks = names.flatMap { holdings(of: $0).owned }
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: String(localized: "Play \(names.count) Artists"), systemImage: "play.fill") {
            guard !tracks.isEmpty else { return }
            AudioPlayer.shared.play(tracks, startingAt: 0)
        })
        menu.addItem(ClosureMenuItem(title: String(localized: "Shuffle All"), systemImage: "shuffle") {
            guard !tracks.isEmpty else { return }
            AudioPlayer.shared.play(tracks.shuffled(), startingAt: 0)
        })
        menu.addItem(ClosureMenuItem(title: String(localized: "Add \(tracks.count) Songs to Queue"), systemImage: "text.append") {
            tracks.forEach { AudioPlayer.shared.addToQueue($0) }
        })
        return menu
    }

    private static func artistMenu(name: String, tracks: [Track], anchor: NSView?) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: String(localized: "View Artist"), systemImage: "music.microphone") {
            LibraryNavigator.revealArtist(name)
        })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: String(localized: "Play All"), systemImage: "play.fill") {
            AudioPlayer.shared.play(tracks, startingAt: 0)
        })
        menu.addItem(ClosureMenuItem(title: String(localized: "Shuffle All"), systemImage: "shuffle") {
            AudioPlayer.shared.play(tracks.shuffled(), startingAt: 0)
        })
        menu.addItem(ClosureMenuItem(title: String(localized: "Play Next"), systemImage: "text.line.first.and.arrowtriangle.forward") {
            for track in tracks.reversed() { AudioPlayer.shared.insertNext(track) }
            MacToast.show(String(localized: "Playing \u{201C}\(name)\u{201D} next"), style: .success, in: anchor?.window)
        })
        menu.addItem(ClosureMenuItem(title: String(localized: "Add to Queue"), systemImage: "text.append") {
            tracks.forEach { AudioPlayer.shared.addToQueue($0) }
            MacToast.show(String(localized: "Added \u{201C}\(name)\u{201D} to queue"), style: .success, in: anchor?.window)
        })
        menu.addItem(ClosureMenuItem(title: String(localized: "Start Station"), systemImage: "dot.radiowaves.left.and.right") {
            AudioPlayer.shared.startStation(seedArtist: name)
            MacToast.show(String(localized: "Station started from \(name)"), style: .success, in: anchor?.window)
        })
        return menu
    }
}

/// Circular artist tile with the photo-resolution chain and hover lift.
final class ArtistGridItem: NSCollectionViewItem {

    static let identifier = NSUserInterfaceItemIdentifier("ArtistGridItem")

    var onOpen: (() -> Void)?
    var onMenu: (() -> NSMenu?)?

    private let artworkTile = ArtworkTileView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private var currentArtist: String?
    private var currentCover: Album?
    private var usesAlbumCover = false
    private var artworkObserver: ArtworkChangeObserver?
    private var photoTask: Task<Void, Never>?

    override func loadView() {
        view = ArtistGridItemView(owner: self)

        artworkTile.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.maximumNumberOfLines = 1

        countLabel.font = .systemFont(ofSize: 11)
        countLabel.textColor = .secondaryLabelColor
        countLabel.alignment = .center
        countLabel.lineBreakMode = .byTruncatingTail

        let labels = NSStackView(views: [nameLabel, countLabel])
        labels.orientation = .vertical
        labels.alignment = .centerX
        labels.spacing = 1
        labels.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(artworkTile)
        view.addSubview(labels)
        NSLayoutConstraint.activate([
            artworkTile.topAnchor.constraint(equalTo: view.topAnchor),
            artworkTile.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            artworkTile.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -20),
            artworkTile.heightAnchor.constraint(equalTo: artworkTile.widthAnchor),

            labels.topAnchor.constraint(equalTo: artworkTile.bottomAnchor, constant: 8),
            labels.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 2),
            labels.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -2),
        ])
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        artworkTile.followsCoverShape = false
        artworkTile.cornerRadius = artworkTile.bounds.width / 2
    }

    /// An artist with no photo wears their first album's cover; this reloads it
    /// when that cover was found or changed, only on tiles that are wearing one.
    private func coverChanged(_ change: CoverChange) {
        guard usesAlbumCover, let name = currentArtist, let cover = currentCover, change.concerns(cover.title) else { return }
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: cover.title, artist: cover.artist) { [weak self] image in
            guard let self, self.currentArtist == name, let image else { return }
            self.artworkTile.showImage(image)
        }
    }

    func configure(name: String, line: String, cover: Album?) {
        currentArtist = name
        currentCover = cover
        usesAlbumCover = false
        if artworkObserver == nil {
            artworkObserver = ArtworkChangeObserver { [weak self] in self?.coverChanged($0) }
        }
        nameLabel.stringValue = name
        nameLabel.toolTip = name
        countLabel.stringValue = line
        view.speak(as: .button, "\(name), \(line)")

        artworkTile.showPlaceholder(seed: name, shimmering: true)
        if let cover,
           let thumbnail = AlbumArtworkCache.shared.thumbnail(forAlbum: cover.title, artist: cover.artist) {
            artworkTile.showImage(thumbnail)
        }
        photoTask?.cancel()
        photoTask = Task { [weak self] in
            let photo = await ArtistImageService.shared.image(for: name)
            guard let self, !Task.isCancelled, self.currentArtist == name else { return }
            if let photo {
                self.artworkTile.showImage(photo)
            } else if let cover {
                self.usesAlbumCover = true
                AlbumArtworkCache.shared.loadThumbnail(forAlbum: cover.title, artist: cover.artist) { [weak self] image in
                    guard let self, self.currentArtist == name else { return }
                    if let image {
                        self.artworkTile.showImage(image)
                    } else {
                        self.artworkTile.stopShimmer()
                    }
                }
            } else {
                self.artworkTile.stopShimmer()
            }
        }
    }

    override var isSelected: Bool {
        didSet {
            artworkTile.layer?.borderWidth = isSelected ? 2.5 : 0
            artworkTile.layer?.borderColor = NSColor.flaccyAccent.cgColor
            view.setAccessibilitySelected(isSelected)
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        photoTask?.cancel()
        photoTask = nil
        currentArtist = nil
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

private final class ArtistGridItemView: NSView {

    private weak var owner: ArtistGridItem?

    init(owner: ArtistGridItem) {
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
