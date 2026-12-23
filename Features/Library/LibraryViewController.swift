import Combine
import MidgarCore
import FlaccyCore
import GRDB
import UIKit
import UniformTypeIdentifiers

final class LibraryViewController: UIViewController, SonglinkShareable {

    let viewModel: LibraryViewModel
    var collectionView: UICollectionView!
    var dataSource: UICollectionViewDiffableDataSource<Int, LibraryItem>!
    var keyboardFocus: ListKeyboardFocus?
    let searchController = UISearchController(searchResultsController: nil)
    let segmentedControl = IdentifiedSegmentedControl(
        items: [String(localized: "Albums"), String(localized: "Songs"), String(localized: "Artists"), GenreCopy.genres, String(localized: "Playlists")],
        identifiers: ["library.tab.albums", "library.tab.songs", "library.tab.artists", "library.tab.genres", "library.tab.playlists"]
    )
    var cancellables = Set<AnyCancellable>()
    let playlistAlbumIndex = PlaylistAlbumIndex()
    var playlistSummariesToken: AnyDatabaseCancellable?
    let impactLight = UIImpactFeedbackGenerator(style: .light)
    let sectionIndexView = SectionIndexView()
    let filterChipsView = FilterChipsView()
    let sourceChipsView = SourceChipsView()
    var chipsHeightConstraint: NSLayoutConstraint!
    var sourceChipsHeightConstraint: NSLayoutConstraint!
    var lastRenderedFilter: LibraryFilter?
    var lastRenderedLayout: LibraryLayoutMode?
    var lastRenderedPlaylistFolders: Bool?
    let selectionFeedback = UISelectionFeedbackGenerator()
    var debutView: LibraryDebutView?
    weak var debutSheet: LibraryDebutSheetController?
    weak var playlistPicker: UIDocumentPickerViewController?
    var renderedDebutAct: LibraryDebutAct?
    var debutSummary: LibraryDebutSummary?
    var fedMosaicKeys = Set<String>()
    let statusBanner = LibraryStatusBanner()
    var statusBannerHeight: NSLayoutConstraint!
    let runwayBanner = TrialRunwayBannerView()
    var runwayBannerHeight: NSLayoutConstraint!
    var runwayBannerRequested = false
    var onSegmentChange: ((LibraryViewModel.Segment) -> Void)?
    var header: CollapsingHeaderView!
    let segmentRow = UIView()
    let emptyStateScrollView = UIScrollView()
    private var barFoot: BarFoot?
    var prewarmedArtworkGeneration = -1
    var artworkPrewarmTask: Task<Void, Never>?
    let firstSnapshotReady = DisplayWarmupSignal()

    /// The root container's view, handed over by `adoptDebutHost(_:)` once the
    /// window is up.
    weak var adoptedDebutHost: UIView?

    /// Where the full-screen Debut lives. The root container's view, so the
    /// showpiece covers the tab bar, the mini player and the other tabs too;
    /// on its own, and until the root hands its view over, the Library hosts it.
    var debutHost: UIView {
        adoptedDebutHost ?? view
    }

    /// Posted each time the Debut leaves the screen, so what waited behind it,
    /// the paywall above all, can go ahead.
    static let debutDidLeaveScreen = Notification.Name("LibraryDebutDidLeaveScreen")

    /// Whether the Debut is what the person is looking at: over the whole app
    /// or in the sheet its line opens. One that has stepped aside is not, and
    /// holds nothing back.
    var debutOwnsScreen: Bool {
        debutCoversApp || debutSheet?.presentingViewController != nil
    }

    /// Whether the Debut stands over the whole app, as it does in a launch that
    /// opened with no library, for as long as there is none.
    var debutCoversApp: Bool {
        guard let debutView else { return false }
        return debutView.superview === debutHost
    }

    /// What to draw for what the router asked for, on this screen and on Home.
    /// `line` is that screen's own status line, or nil while it is not up.
    ///
    /// A Debut that begins in an app already open covers nothing, since
    /// somebody may be reading or choosing something by then: its build is told
    /// on the line, as any other is, from the first file it finds. The line
    /// then stays through the beat between the last file and the first lookup.
    /// Everything on the page hangs under it, and would jump up and down again
    /// just as somebody sees their music for the first time.
    func surfaceToDraw(
        for state: LibraryViewModel.LibraryLoadState, line: LibraryStatusBanner?
    ) -> LibrarySurface {
        switch state.surface {
        case .ambient:
            return .ambient
        case .debut:
            guard !debutCoversApp else { return .debut }
            return state.progress.isActive && state.progress.filesFound > 0 ? .ambient : .none
        case .none:
            guard viewModel.debutIsPending, viewModel.debutAct == .finishing else { return .none }
            let jobHasBegun = state.job.activity == .running && state.job.remaining > 0
            return jobHasBegun || line?.tellsOfALoad == true ? .ambient : .none
        }
    }

    /// Whether the line that counts the job down opens the Debut rather than
    /// the report of what was looked up.
    var debutWaitsBehindItsLine: Bool {
        viewModel.debutIsPending && debutView != nil
    }
    let emptyStateIconView = UIImageView(image: UIImage(systemName: "music.note.list"))
    let emptyStateLabel = UILabel()
    let trialStartsLabel = UILabel()
    var lastRenderedSegment: LibraryViewModel.Segment?
    lazy var addMusicButton: UIButton = {
        var config = UIButton.Configuration.borderedProminent()
        config.title = String(localized: "Add Music")
        config.image = UIImage(systemName: "plus")
        config.imagePadding = 8
        config.cornerStyle = .large
        return UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            self?.importTapped()
        })
    }()
    lazy var wifiTransferButton: UIButton = {
        var config = UIButton.Configuration.bordered()
        config.title = HomeCopy.sendFromComputer
        config.subtitle = HomeCopy.sendFromComputerDetail
        config.image = UIImage(systemName: "wifi")
        config.imagePadding = 8
        config.titleAlignment = .center
        config.cornerStyle = .large
        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            self?.presentWiFiTransfer()
        })
        button.accessibilityIdentifier = "library.wifiTransfer"
        return button
    }()
    lazy var sampleMusicButton: UIButton = {
        var config = UIButton.Configuration.bordered()
        config.title = String(localized: "Add Sample Music")
        config.subtitle = String(localized: "Bach, lossless, free · 130 MB")
        config.image = UIImage(systemName: "arrow.down.circle")
        config.imagePadding = 8
        config.titleAlignment = .center
        config.cornerStyle = .large
        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            self?.sampleMusicTapped()
        })
        return button
    }()
    lazy var computerGuideButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.title = String(localized: "Moving music from a computer")
        config.image = UIImage(systemName: "laptopcomputer.and.iphone")
        config.imagePadding = 6
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .preferredFont(forTextStyle: .subheadline)
            return attributes
        }
        return UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            self?.presentComputerTransferGuide()
        })
    }()
    lazy var streamButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.title = String(localized: "Stream from a computer or server")
        config.image = UIImage(systemName: "server.rack")
        config.imagePadding = 6
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .preferredFont(forTextStyle: .subheadline)
            return attributes
        }
        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            self?.presentStreamChoice()
        })
        button.accessibilityIdentifier = "library.stream"
        return button
    }()
    lazy var emptyStateView: UIView = {
        let container = UIView()

        let imageView = emptyStateIconView
        imageView.tintColor = .flaccyTertiaryLabel
        imageView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 56, weight: .thin)
        imageView.contentMode = .scaleAspectFit

        let label = emptyStateLabel
        label.textColor = .flaccySecondaryLabel
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.textAlignment = .center

        let buttons = UIStackView(arrangedSubviews: [addMusicButton, wifiTransferButton, sampleMusicButton])
        buttons.axis = .vertical
        buttons.spacing = 10
        buttons.alignment = .fill
        let preferredButtonWidth = buttons.widthAnchor.constraint(equalToConstant: 300)
        preferredButtonWidth.priority = .defaultHigh

        let footnote = trialStartsLabel
        footnote.text = PaywallCopy.trialStartsLine
        footnote.textColor = .flaccyTertiaryLabel
        footnote.font = .preferredFont(forTextStyle: .footnote)
        footnote.adjustsFontForContentSizeCategory = true
        footnote.numberOfLines = 0
        footnote.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [imageView, label, buttons, computerGuideButton, streamButton, footnote])
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .center
        stack.setCustomSpacing(24, after: label)
        stack.setCustomSpacing(6, after: buttons)
        stack.setCustomSpacing(0, after: computerGuideButton)
        stack.setCustomSpacing(14, after: streamButton)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let scrollView = emptyStateScrollView
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.contentInsetAdjustmentBehavior = .automatic
        scrollView.showsVerticalScrollIndicator = false
        let page = UIView()
        page.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(stack)
        scrollView.addSubview(page)
        container.addSubview(scrollView)

        let centered = stack.centerYAnchor.constraint(equalTo: page.centerYAnchor, constant: -40)
        centered.priority = .defaultHigh
        NSLayoutConstraint.activate([
            preferredButtonWidth,
            buttons.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
            scrollView.topAnchor.constraint(equalTo: container.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            page.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            page.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            page.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            page.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            page.heightAnchor.constraint(greaterThanOrEqualTo: scrollView.frameLayoutGuide.heightAnchor),
            stack.centerXAnchor.constraint(equalTo: page.centerXAnchor),
            centered,
            stack.topAnchor.constraint(greaterThanOrEqualTo: page.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: page.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: page.leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: page.trailingAnchor, constant: -32),
        ])

        return container
    }()

    init(viewModel: LibraryViewModel = LibraryViewModel()) {
        self.viewModel = viewModel
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        FlaccyLifestream.opened(.library)
        if barFoot == nil { barFoot = makeBarFoot() }
        barFoot?.read(showsVerticalBar)
        barFoot?.apply(to: navigationController, on: self)
        guard viewModel.currentSegment == .playlists else { return }
        playlistAlbumIndex.invalidate()
        reconfigureVisibleItems()
        viewModel.reloadSmartPlaylists()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .flaccyBackground

        installDebutViewIfNeeded()

        setupSearchController()
        setupCollectionView()
        keyboardFocus = ListKeyboardFocus(collectionView: collectionView)
        setupHeader()
        setupSegmentedControl()
        setupFilterChips()
        setupSourceChips()
        setupRunwayBanner()
        setupStatusBanner()
        setupSectionIndex()
        configureDataSource()
        if let debutView { debutHost.bringSubviewToFront(debutView) }
        bindViewModel()
        observeTheme()
        updateRightBarButton(for: .albums)
        updateChips(for: .albums)
        #if DEBUG
        driveSampleFlowIfRequested()
        #endif

        let settingsItem = UIBarButtonItem(
            image: UIImage(systemName: "gearshape"),
            primaryAction: UIAction { [weak self] _ in self?.presentSettings() }
        )
        settingsItem.accessibilityIdentifier = "library.settings"
        navigationItem.leftBarButtonItem = settingsItem

        viewModel.restorePlaybackState()
        Task { await viewModel.loadLibrary() }

        observeWantlist()
        playlistSummariesToken = DatabaseManager.shared.observePlaylistSummaries { [weak self] _ in
            self?.viewModel.refreshPlaylists()
            self?.playlistAlbumIndex.invalidate()
            self?.invalidateTabArtworkPrewarm()
            self?.prewarmTabArtworkIfNeeded()
        }
    }

    /// Runs `action` with the Library on screen. Pickers, sheets and toasts the
    /// Library raises need its view in a window, so from any other tab the
    /// Library is brought forward first.
    func performWhenVisible(_ action: @escaping () -> Void) {
        guard view.window == nil, let tabs = tabBarController as? AppTabBarController else {
            action()
            return
        }
        tabs.show(.library)
        DispatchQueue.main.async { action() }
    }

    func select(segment: LibraryViewModel.Segment) {
        loadViewIfNeeded()
        segmentedControl.selectedSegmentIndex = segment.rawValue
        segmentedControl.sendActions(for: .valueChanged)
    }

    /// Opens the Albums segment on its Recently Added pivot, the way Home's
    /// "See All" asks for it.
    func showRecentlyAdded() {
        select(segment: .albums)
        viewModel.setFilter(.recentlyAdded)
    }

    func demoSelect(segment: LibraryViewModel.Segment) {
        select(segment: segment)
    }

    override var keyCommands: [UIKeyCommand]? {
        (super.keyCommands ?? []) + ListKeyboardFocus.keyCommands(action: #selector(keyboardFocusCommand(_:)))
    }

    @objc func keyboardFocusCommand(_ command: UIKeyCommand) {
        keyboardFocus?.handle(command)
    }

    func observeWantlist() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(wantlistDidChange), name: WantlistService.didChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(wantlistDidResolve(_:)), name: WantlistService.didResolveItems, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(entitlementDidChange), name: PurchaseManager.stateDidChange, object: nil
        )
    }

    @objc func entitlementDidChange() {
        updateEmptyState()
    }

    @objc func wantlistDidChange() {
        var snapshot = dataSource.snapshot()
        guard snapshot.itemIdentifiers.contains(.wantlist) else { return }
        snapshot.reconfigureItems([.wantlist])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    @objc func wantlistDidResolve(_ notification: Notification) {
        guard let names = notification.userInfo?["names"] as? [String], !names.isEmpty else { return }
        let summary = names.count == 1
            ? String(localized: "Crossed off your Wantlist: \(names[0])")
            : String(localized: "Crossed off your Wantlist: \(names[0]) and \(names.count - 1) more")
        ToastView.show(summary, in: view, style: .success)
        wantlistDidChange()
    }

    func setupSearchController() {
        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = String(localized: "Albums, Artists, Songs")
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = true
        navigationItem.preferredSearchBarPlacement = .stacked
        navigationItem.largeTitleDisplayMode = .never
        definesPresentationContext = true
    }

    /// The picker, chips and banners ride over the list in one header that
    /// scrolls away with it and returns on the first move back up, so the
    /// library gets the whole screen while it is being browsed.
    func setupHeader() {
        header = CollapsingHeaderView(following: collectionView)
        header.onHeightChange = { [weak self] height in
            self?.emptyStateScrollView.contentInset.top = height
        }
        view.addSubview(header)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        setContentScrollView(collectionView)
        guard #unavailable(iOS 26.0) else { return }
        let bar = UINavigationBarAppearance()
        bar.configureWithDefaultBackground()
        bar.shadowColor = .clear
        navigationItem.standardAppearance = bar
    }

    /// Hosts the segment picker as a full-width control at the top of the header
    /// rather than as a width-constrained `titleView`, so all five titles render
    /// without truncation across device widths and Dynamic Type sizes.
    func setupSegmentedControl() {
        segmentedControl.selectedSegmentIndex = 0
        segmentedControl.apportionsSegmentWidthsByContent = false
        segmentedControl.translatesAutoresizingMaskIntoConstraints = false
        for state: UIControl.State in [.normal, .selected] {
            segmentedControl.setTitleTextAttributes(
                [.font: UIFont.scaled(.subheadline, size: 13, weight: .semibold)], for: state
            )
        }
        segmentedControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.impactLight.impactOccurred()
            let segment = LibraryViewModel.Segment(rawValue: self.segmentedControl.selectedSegmentIndex) ?? .albums
            self.endSearch()
            self.viewModel.switchSegment(to: segment)
            self.updateRightBarButton(for: segment)
            self.updateChips(for: segment)
            self.updateSectionIndex()
            self.updatePivotTitle()
            self.onSegmentChange?(segment)
        }, for: .valueChanged)
        segmentRow.addSubview(segmentedControl)
        header.stack.addArrangedSubview(segmentRow)
        NSLayoutConstraint.activate([
            segmentedControl.topAnchor.constraint(equalTo: segmentRow.topAnchor, constant: 8),
            segmentedControl.bottomAnchor.constraint(equalTo: segmentRow.bottomAnchor, constant: -8),
            segmentedControl.leadingAnchor.constraint(equalTo: segmentRow.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            segmentedControl.trailingAnchor.constraint(equalTo: segmentRow.safeAreaLayoutGuide.trailingAnchor, constant: -16),
        ])
    }

    /// Rebuilds the compositional layout for the current mode and reapplies the
    /// snapshot, optionally under a sub-350ms crossfade unless Reduce Motion is on.
    func applyLayoutAndSnapshot(crossfade: Bool) {
        let segment = viewModel.currentSegment
        let layout = viewModel.currentLayoutMode
        let snapshot = viewModel.currentSnapshot()
        let apply = { [weak self] in
            guard let self else { return }
            self.applyLibrarySnapshot(
                snapshot,
                segment: segment,
                layout: layout,
                forceLayout: true,
                useReload: true
            )
        }
        if crossfade, !UIAccessibility.isReduceMotionEnabled, snapshot.numberOfItems < 80 {
            UIView.transition(
                with: collectionView, duration: 0.2,
                options: [.transitionCrossDissolve, .allowUserInteraction],
                animations: apply
            )
        } else {
            apply()
        }
    }

    /// Applies a library snapshot with the cheapest path available: only rebuild
    /// the compositional layout when segment/layout mode change, and use
    /// reload-data (skip O(n) diff) when swapping entire lists.
    func applyLibrarySnapshot(
        _ snapshot: LibraryViewModel.Snapshot,
        segment: LibraryViewModel.Segment,
        layout: LibraryLayoutMode,
        forceLayout: Bool,
        useReload: Bool
    ) {
        let hasPlaylistFolders = segment == .playlists && !viewModel.folders.isEmpty
        let needsLayout = forceLayout
            || lastRenderedSegment != segment
            || lastRenderedLayout != layout
            || (segment == .playlists && lastRenderedPlaylistFolders != hasPlaylistFolders)
        if needsLayout {
            collectionView.setCollectionViewLayout(createLayout(for: segment), animated: false)
            lastRenderedLayout = layout
            if segment == .playlists { lastRenderedPlaylistFolders = hasPlaylistFolders }
        }
        if useReload {
            dataSource.applySnapshotUsingReloadData(snapshot)
        } else {
            dataSource.apply(snapshot, animatingDifferences: false)
        }
        updateEmptyState()
        updateSectionIndex()
        prewarmTabArtworkIfNeeded()
        firstSnapshotReady.signal()
    }

    /// Hides the segmented picker while a sidebar lists the same pivots, and
    /// names the pivot in the navigation bar instead.
    func setSegmentPickerHidden(_ hidden: Bool) {
        loadViewIfNeeded()
        guard segmentedControl.isHidden != hidden else { return }
        segmentedControl.isHidden = hidden
        segmentRow.isHidden = hidden
        updatePivotTitle()
        view.layoutIfNeeded()
    }

    func updatePivotTitle() {
        navigationItem.title = segmentedControl.isHidden ? viewModel.currentSegment.title : nil
    }

    /// Opens Make a Playlist, where a sentence becomes a playlist from the library.
    func makePlaylistTapped(presentingFrom presenter: UIViewController? = nil) {
        impactLight.impactOccurred()
        PlaylistMakerViewController.present(from: presenter ?? self)
    }

    func createPlaylistTapped(presentingFrom presenter: UIViewController? = nil) {
        createPlaylistTapped(inFolder: nil, presentingFrom: presenter)
    }

    func createPlaylistTapped(inFolder folderId: Int64?, presentingFrom presenter: UIViewController? = nil) {
        impactLight.impactOccurred()
        PlaylistWriter.promptNew(with: [], from: presenter ?? self, folderId: folderId) { [weak self] playlist in
            guard let self, let id = playlist.id else { return }
            self.viewModel.refreshPlaylists()
            let detail = PlaylistDetailViewController(playlistId: id, playlistName: playlist.name)
            if let tabs = self.tabBarController as? AppTabBarController {
                tabs.pushOnSelected(detail)
            } else {
                self.navigationController?.pushViewController(detail, animated: true)
            }
        }
    }

    /// Opens the smart playlist editor and, once a playlist is made, its page.
    func createSmartPlaylistTapped(presentingFrom presenter: UIViewController? = nil) {
        SmartPlaylistEditorViewController.present(from: presenter ?? self) { [weak self] id in
            guard let self else { return }
            let name = (try? DatabaseManager.shared.fetchSmartPlaylist(id: id))?.name ?? ""
            let page = SmartPlaylistViewController(playlistID: id, name: name)
            if let tabs = self.tabBarController as? AppTabBarController {
                tabs.pushOnSelected(page)
            } else {
                self.navigationController?.pushViewController(page, animated: true)
            }
        }
    }

    @objc func smartPlaylistsDidChange() {
        viewModel.reloadSmartPlaylists()
    }

    func setupFilterChips() {
        filterChipsView.translatesAutoresizingMaskIntoConstraints = false
        filterChipsView.onSelect = { [weak self] filter in
            self?.viewModel.setFilter(filter)
            self?.updateSectionIndex()
        }
        header.stack.addArrangedSubview(filterChipsView)
        chipsHeightConstraint = filterChipsView.heightAnchor.constraint(equalToConstant: 46)
        chipsHeightConstraint.isActive = true
    }

    func updateChips(for segment: LibraryViewModel.Segment) {
        let showsChips = segment == .albums || segment == .songs
        filterChipsView.isHidden = !showsChips
        chipsHeightConstraint.constant = showsChips ? 46 : 0
        updateSourceChips(for: segment)
        guard showsChips else { return }
        filterChipsView.configure(filters: viewModel.availableFilters(), selected: viewModel.filter)
    }

    func setupSourceChips() {
        sourceChipsView.translatesAutoresizingMaskIntoConstraints = false
        sourceChipsView.isHidden = true
        sourceChipsView.accessibilityIdentifier = "library.sourceChips"
        sourceChipsView.onSelect = { [weak self] source in
            self?.viewModel.setSource(source)
            self?.updateSectionIndex()
        }
        header.stack.addArrangedSubview(sourceChipsView)
        sourceChipsHeightConstraint = sourceChipsView.heightAnchor.constraint(equalToConstant: 0)
        sourceChipsHeightConstraint.isActive = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(remoteServersDidChange), name: RemoteServers.didChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(serverSyncChangesDidArrive), name: ServerSyncLifecycle.changesDidArrive, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(serverSyncChangesDidArrive), name: PlaylistMakerViewController.didSave, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(smartPlaylistsDidChange), name: SmartPlaylistLibrary.didChange, object: nil
        )
    }

    @objc func serverSyncChangesDidArrive() {
        viewModel.refreshPlaylists()
    }

    @objc func remoteServersDidChange() {
        viewModel.dropUnofferedFilter()
        updateChips(for: viewModel.currentSegment)
    }

    /// Shows the source row on Albums and Songs while a server is added, and widens the list to
    /// every source when the one it was narrowed to is gone.
    func updateSourceChips(for segment: LibraryViewModel.Segment) {
        let choices = viewModel.sourceChoices()
        if let source = viewModel.source, !choices.contains(where: { $0.source == source }) {
            viewModel.setSource(nil)
        }
        let shows = (segment == .albums || segment == .songs) && !choices.isEmpty
        sourceChipsView.isHidden = !shows
        sourceChipsHeightConstraint.constant = shows ? 42 : 0
        guard shows else { return }
        sourceChipsView.configure(choices: choices, selected: viewModel.source)
    }

    func setupCollectionView() {
        collectionView = FoldAwareCollectionView(frame: .zero, collectionViewLayout: createLayout(for: .albums))
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.delegate = self
        if DeviceKind.isPad { collectionView.dragDelegate = self }
        collectionView.prefetchDataSource = self
        collectionView.backgroundColor = .clear
        collectionView.keyboardDismissMode = .onDrag

        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    func setupSectionIndex() {
        sectionIndexView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(sectionIndexView)

        NSLayoutConstraint.activate([
            sectionIndexView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 2),
            sectionIndexView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            sectionIndexView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
            sectionIndexView.widthAnchor.constraint(equalToConstant: 16),
        ])

        sectionIndexView.onSelectIndex = { [weak self] letter in
            guard let self,
                  let itemIndex = self.viewModel.indexOfFirstItem(forLetter: letter) else { return }
            let section = self.viewModel.currentSegment == .albums
                && self.dataSource.snapshot().numberOfSections > 1 ? 1 : 0
            guard section < self.collectionView.numberOfSections,
                  itemIndex < self.collectionView.numberOfItems(inSection: section) else { return }
            let indexPath = IndexPath(item: itemIndex, section: section)
            self.collectionView.scrollToItem(at: indexPath, at: .top, animated: false)
            self.settleJump(to: indexPath)
        }
    }

    /// Checks an index jump once the list has laid out, and corrects it at
    /// most twice. A jump made while the search bar is showing collapses the
    /// bar, and the list's next layout pass then puts the list back at its top
    /// (iOS 18 and 27 alike): the jump is made again. A jump that held but left
    /// its row above or below the header's edge is moved by the difference. It
    /// never forces a layout pass itself: doing that between the two jumps hung
    /// the app on iOS 18.
    func settleJump(to indexPath: IndexPath, attemptsLeft: Int = 2) {
        guard attemptsLeft > 0 else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let list = self.collectionView,
                  indexPath.section < list.numberOfSections,
                  indexPath.item < list.numberOfItems(inSection: indexPath.section) else { return }
            let edge = list.contentOffset.y + list.adjustedContentInset.top
            if let row = list.cellForItem(at: indexPath), edge >= 1 {
                let gap = row.frame.minY - edge
                guard abs(gap) >= 1 else { return }
                list.contentOffset.y += gap
            } else {
                list.scrollToItem(at: indexPath, at: .top, animated: false)
            }
            self.settleJump(to: indexPath, attemptsLeft: attemptsLeft - 1)
        }
    }

    func updateEmptyState() {
        switch viewModel.emptyState {
        case .none:
            collectionView.backgroundView = nil
        case .noLibrary:
            emptyStateIconView.image = UIImage(systemName: "music.note.list")
            emptyStateLabel.text = String(localized: "Add songs or whole folders from iCloud Drive, a USB drive, or a network share you've connected in the Files app.")
            addMusicButton.isHidden = false
            wifiTransferButton.isHidden = false
            sampleMusicButton.isHidden = false
            computerGuideButton.isHidden = false
            streamButton.isHidden = false
            applySampleButtonState()
            let waitingLine = PaywallCopy.waitingLine(for: PurchaseManager.shared.state)
            trialStartsLabel.text = waitingLine
            trialStartsLabel.isHidden = waitingLine == nil
            collectionView.backgroundView = emptyStateView
        case .noGenres:
            emptyStateIconView.image = UIImage(systemName: LibraryViewModel.Segment.genres.symbolName)
            emptyStateLabel.text = GenreCopy.emptyMessage
            addMusicButton.isHidden = true
            wifiTransferButton.isHidden = true
            sampleMusicButton.isHidden = true
            computerGuideButton.isHidden = true
            streamButton.isHidden = true
            trialStartsLabel.isHidden = true
            collectionView.backgroundView = emptyStateView
        case .noSearchResults(let query):
            emptyStateIconView.image = UIImage(systemName: "magnifyingglass")
            emptyStateLabel.text = String(localized: "No results for \u{201C}\(query)\u{201D}")
            addMusicButton.isHidden = true
            wifiTransferButton.isHidden = true
            sampleMusicButton.isHidden = true
            computerGuideButton.isHidden = true
            streamButton.isHidden = true
            trialStartsLabel.isHidden = true
            collectionView.backgroundView = emptyStateView
        }
    }

    /// Music that lives elsewhere: the computer that shares it with Flaccy Server, or a Subsonic server such as Navidrome.
    func presentStreamChoice() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let sheet = UIAlertController(title: String(localized: "Where does it play from?"), message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: String(localized: "Flaccy Server on My Computer"), style: .default) { [weak self] _ in
            self?.presentServerGuide()
        })
        sheet.addAction(UIAlertAction(title: String(localized: "Navidrome or Another Subsonic Server"), style: .default) { [weak self] _ in
            guard let self else { return }
            AddServerViewController.present(from: self, servers: RemoteServersViewModel())
        })
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = streamButton
        present(sheet, animated: true)
    }

    func presentServerGuide() {
        ServerSetupGuideViewController.presentClosable(from: self)
    }

    func updateSectionIndex() {
        let shouldShow = viewModel.currentSegment != .playlists
            && viewModel.filter == .all
            && viewModel.isCurrentSortAlphabetical
            && viewModel.currentLayoutMode != .carousel
        let titles = shouldShow ? viewModel.indexTitles() : []
        sectionIndexView.update(titles: titles)
        sectionIndexView.isHidden = !shouldShow || titles.count < 5
        if !sectionIndexView.isHidden {
            view.bringSubviewToFront(sectionIndexView)
        }
    }

    /// Renders exactly the surface the router asked for, and nothing derived.
    ///
    /// The Debut is repainted on **every** snapshot, before visibility is
    /// decided. Painting it only inside the "is it showing?" branch is what left
    /// the ring frozen at 1%: the restored library flipped the branch between
    /// the first snapshot and the second, so the second never reached the view.
    func render(loadState state: LibraryViewModel.LibraryLoadState, animated: Bool = true) {
        updateDebut(with: state)

        switch surfaceToDraw(for: state, line: statusBannerHeight.constant > 0 ? statusBanner : nil) {
        case .debut:
            showDebut()
            setStatusBanner(visible: false, animated: false)
        case .ambient:
            demoteDebutToSheet()
            if let sync = RemoteSyncStatus.shared.current {
                showRemoteSync(sync, animated: animated)
            } else {
                showAmbient(state, animated: animated)
            }
        case .none:
            demoteDebutToSheet()
            if let sync = RemoteSyncStatus.shared.current {
                showRemoteSync(sync, animated: animated)
            } else {
                setStatusBanner(visible: false, animated: animated)
            }
        }
        applyRunwayBannerVisibility(animated: animated)
    }

}

extension LibraryViewController: EscapeDismissing {

    var canDismissWithEscape: Bool { searchController.isActive }

    func dismissWithEscape() {
        endSearch()
    }

    /// Empties and closes the search bar. A search belongs to the segment it
    /// was typed in, so choosing another segment ends it as Escape does.
    func endSearch() {
        guard searchController.isActive || !(searchController.searchBar.text ?? "").isEmpty else { return }
        searchController.searchBar.text = nil
        searchController.isActive = false
        searchController.searchBar.resignFirstResponder()
        updateSearchResults(for: searchController)
    }
}
