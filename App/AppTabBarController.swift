import FlaccyCore
import MidgarCore
import QuartzCore
import UIKit

/// The root navigation: Home, Library, Recap and Search, with the mini player
/// riding above the tab bar. On an iPad the same tabs grow into a sidebar
/// (`PadSidebar`). Every screen that used to push onto the Library's stack now
/// pushes onto the stack of whichever tab is selected.
final class AppTabBarController: UITabBarController {

    enum Destination: String, CaseIterable {
        case home
        case library
        case recap
        case search
    }

    let library = LibraryViewController()
    let home: HomeViewController
    let recapController = ChartsViewController()
    let search: SearchViewController

    let homeNavigation: UINavigationController
    let libraryNavigation: UINavigationController
    let recapNavigation: UINavigationController
    let searchNavigation: UINavigationController

    var onMiniPlayerTap: (() -> Void)?

    /// True while the window is split and Now Playing is a pane of its own, so
    /// a second mini player in the tab accessory would only repeat it.
    var suppressesMiniPlayer = false {
        didSet {
            guard suppressesMiniPlayer != oldValue else { return }
            updateMiniPlayer(track: lastMiniPlayerTrack, isPlaying: lastMiniPlayerIsPlaying)
        }
    }

    /// The room the floating dock takes above the tab bar before iOS 26, so
    /// scrolling content stops above it instead of under it.
    var dockClearance: CGFloat = 0 {
        didSet {
            guard dockClearance != oldValue else { return }
            applyDockClearance()
        }
    }

    private var lastMiniPlayerTrack: Track?
    private var lastMiniPlayerIsPlaying = false

    private var tabsByDestination: [Destination: UITab] = [:]
    private(set) var padSidebar: PadSidebar?

    private lazy var accessoryMiniPlayer: MiniPlayerView = {
        let mini = MiniPlayerView()
        mini.style = .accessory
        mini.foldsToAccessoryWidth = true
        mini.onTap = { [weak self] in self?.onMiniPlayerTap?() }
        if padSidebar != nil { mini.addInteraction(UIContextMenuInteraction(delegate: self)) }
        return mini
    }()

    /// Called whenever the bottom accessory is added, removed or resized, so
    /// the player overlay can hand its copy to the frame the system just gave
    /// it instead of keeping a stale one (or its own floating dock on top).
    var onAccessoryLayoutChange: (() -> Void)?

    /// Whether the accessory is wearing its inline layout right now.
    var accessoryIsInline: Bool { accessoryMiniPlayer.isCompact }

    /// Whether the system holds a bottom accessory at all, laid out or not.
    var hasBottomAccessory: Bool {
        if #available(iOS 26.0, *) { return bottomAccessory != nil }
        return false
    }

    private var lastAccessoryContentSize = CGSize.zero
    private var lastHadAccessory = false

    init() {
        home = HomeViewController(libraryViewModel: library.viewModel, library: library)
        search = SearchViewController(libraryViewModel: library.viewModel)
        homeNavigation = UINavigationController(rootViewController: home)
        libraryNavigation = UINavigationController(rootViewController: library)
        recapNavigation = UINavigationController(rootViewController: recapController)
        searchNavigation = UINavigationController(rootViewController: search)
        super.init(nibName: nil, bundle: nil)

        homeNavigation.navigationBar.prefersLargeTitles = true
        libraryNavigation.navigationBar.prefersLargeTitles = false
        recapNavigation.navigationBar.prefersLargeTitles = false
        searchNavigation.navigationBar.prefersLargeTitles = true
        home.tabController = self
        if UIDevice.current.userInterfaceIdiom == .pad { // duo-audit:ignore the sidebar tab set is iPad policy: UIKit offers an iPhone no sidebar, the Duo's inner display included (27.1, measured)
            configurePadTabs()
        } else {
            configureTabs()
        }
        if #available(iOS 26.0, *) {
            tabBarMinimizeBehavior = .onScrollDown
        } else {
            keepBarBackground()
        }
        VerticalBar.observe(self) { tabs in tabs.verticalBarDidMove() }
    }

    /// Whether the system's own tab accessory carries the mini player. It can
    /// only do that while the bar runs across the bottom: with the bar down a
    /// side edge the accessory floats at the bottom of the window with a
    /// capsule narrower than its contents, which clipped the artwork and the
    /// title, so the player keeps its own dock there and the content keeps room
    /// for it.
    private var usesSystemMiniPlayerAccessory: Bool {
        guard #available(iOS 26.0, *) else { return false }
        return !VerticalBar.isPresent(in: traitCollection)
    }

    /// The bar moved to another edge, or lost its vertical edge by folding or
    /// turning: the mini player changes home and the content takes or gives up
    /// the dock's room.
    private func verticalBarDidMove() {
        MidgarLog.debug(
            "Bars moved: vertical \(VerticalBar.isPresent(in: traitCollection)), "
                + "system accessory \(usesSystemMiniPlayerAccessory), dock clearance \(dockClearance)",
            category: .ui
        )
        updateMiniPlayer(track: lastMiniPlayerTrack, isPlaying: lastMiniPlayerIsPlaying)
        applyDockClearance()
        parent?.view.setNeedsLayout()
    }

    /// Gives the bar its material wherever the content is scrolled to. Before
    /// iOS 26 it drew no background at all over the rows and cards under it
    /// (seen on an iPhone XS on iOS 18.7), so they showed straight through
    /// the tabs and their names ran into each other.
    private func keepBarBackground() {
        let appearance = UITabBarAppearance()
        appearance.configureWithDefaultBackground()
        tabBar.standardAppearance = appearance
        tabBar.scrollEdgeAppearance = appearance
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        library.loadViewIfNeeded()
    }

    static var isWarmingTabsForDisplay = false
    private var displayWarmupCover: UIView?
    private var displayWarmupBegan: CFTimeInterval = 0

    /// Shows a launch cover over the window and visits every tab once behind it
    /// before Home's first frame is allowed up. UIKit builds a tab's first frame
    /// from scratch — its cells, bar material and layer tree — and that work
    /// only happens when the tab is first put on screen; doing it under the cover
    /// keeps every later first visit smooth without blocking Home.
    func beginDisplayWarmup(in window: UIWindow) {
        guard padSidebar == nil, Self.shouldWarmDisplay, displayWarmupCover == nil else { return }
        let bounds = CGRect(origin: .zero, size: window.bounds.size)
        search.loadViewIfNeeded()
        search.view.frame = bounds
        recapController.loadViewIfNeeded()
        recapController.prewarmForDisplay()
        recapController.view.frame = bounds
        let cover = LaunchCoverView(frame: window.bounds)
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cover.isUserInteractionEnabled = true
        window.addSubview(cover)
        displayWarmupCover = cover
        displayWarmupBegan = CACurrentMediaTime()
        Self.isWarmingTabsForDisplay = true
        Task { @MainActor [weak self] in await self?.runDisplayWarmup() }
    }

    private static var shouldWarmDisplay: Bool {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if environment["FLACCY_TAB_WARMUP"] == "0" { return false }
        if environment["FLACCY_TAB_WARMUP"] == "1" { return true }
        if environment["FLACCY_ROUTE"] != nil || environment["FLACCY_DEBUT"] == "1" { return false }
        if CommandLine.arguments.contains(where: {
            $0.hasPrefix("--exercise-") || $0 == "--show-screen" || $0 == "--shot-library-header"
        }) { return false }
        #endif
        return true
    }

    private func runDisplayWarmup() async {
        guard let window = view.window, window.bounds.width > 0 else {
            finishDisplayWarmup()
            return
        }
        if let tab = tabsByDestination[.search] {
            await showForWarmup(tab)
        }
        if let tab = tabsByDestination[.recap] {
            selectedTab = tab
            _ = await recapController.firstContentReady.wait(timeout: .milliseconds(350))
            await settleWarmupTab()
        }
        let libraryReady = await library.firstSnapshotReady.wait(timeout: .milliseconds(650))
        if libraryReady, let tab = tabsByDestination[.library] {
            await showForWarmup(tab)
        }
        if let tab = tabsByDestination[.home] {
            selectedTab = tab
            await settleWarmupTab()
        }
        finishDisplayWarmup()
    }

    private func showForWarmup(_ tab: UITab) async {
        UIView.performWithoutAnimation { selectedTab = tab }
        await settleWarmupTab()
    }

    private func settleWarmupTab() async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(16))
    }

    private func finishDisplayWarmup() {
        guard Self.isWarmingTabsForDisplay else { return }
        Self.isWarmingTabsForDisplay = false
        displayWarmupCover?.removeFromSuperview()
        displayWarmupCover = nil
        let elapsed = Int((CACurrentMediaTime() - displayWarmupBegan) * 1000)
        MidgarLog.info("Tabs warmed for their first visit in \(elapsed) ms", category: .performance)
        NotificationCenter.default.post(name: HomeLaunchGate.displayWarmupDidFinish, object: nil)
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        padSidebar?.notifyPivotPlacement()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        applyDockClearance()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        keepMiniPlayerInItsHome()
        notifyAccessoryLayoutIfNeeded()
    }

    /// Re-checks, on every layout pass, that the mini player is in the home the
    /// bars ask for now. The accessory is created and removed by trait changes
    /// alone, which can arrive before the bar has resolved its edge: a device
    /// that opened on the inner display and was handed to the cover kept the
    /// system's accessory as well as the floating dock, two players drawn one
    /// over the other.
    private func keepMiniPlayerInItsHome() {
        guard #available(iOS 26.0, *) else { return }
        let wantsAccessory = usesSystemMiniPlayerAccessory && lastMiniPlayerTrack != nil && !suppressesMiniPlayer
        guard wantsAccessory != (bottomAccessory != nil) else { return }
        updateMiniPlayer(track: lastMiniPlayerTrack, isPlaying: lastMiniPlayerIsPlaying)
    }

    private func notifyAccessoryLayoutIfNeeded() {
        guard #available(iOS 26.0, *) else { return }
        guard let accessory = bottomAccessory else {
            guard lastHadAccessory else { return }
            lastHadAccessory = false
            lastAccessoryContentSize = .zero
            onAccessoryLayoutChange?()
            return
        }
        lastHadAccessory = true
        let size = accessory.contentView.bounds.size
        guard size != lastAccessoryContentSize else { return }
        lastAccessoryContentSize = size
        onAccessoryLayoutChange?()
    }

    /// Gives the dock's room to each tab's own stack while the bar runs along
    /// the bottom (every iPhone, an iPad in a narrow window): a bottom bar grows
    /// by whatever this controller's safe area adds, which lifted it off the
    /// screen's edge and left the dock covering the last rows. With the bar at
    /// the top or a sidebar, this controller takes it, so the sidebar's last
    /// rows stay clear of the dock too. Nothing is added while the system's tab
    /// accessory carries the player, because that reserves its own space.
    private func applyDockClearance() {
        guard !usesSystemMiniPlayerAccessory else { return }
        let barAlongBottom = traitCollection.userInterfaceIdiom == .phone || traitCollection.horizontalSizeClass == .compact // duo-audit:ignore runs only before iOS 26, which no iPhone Duo has
        let own = barAlongBottom ? 0 : dockClearance
        let perTab = dockClearance - own
        if additionalSafeAreaInsets.bottom != own { additionalSafeAreaInsets.bottom = own }
        for child in children where child.additionalSafeAreaInsets.bottom != perTab {
            child.additionalSafeAreaInsets.bottom = perTab
        }
    }

    private func configureTabs() {
        mode = .tabBar
        let homeTab = Self.tab(FlaccySidebarOutline.home) { [homeNavigation] in homeNavigation }
        let libraryTab = Self.tab(FlaccySidebarOutline.library) { [libraryNavigation] in libraryNavigation }
        let recapTab = Self.tab(FlaccySidebarOutline.recap) { [recapNavigation] in recapNavigation }
        let searchTab = UISearchTab { [searchNavigation] _ in searchNavigation }
        tabsByDestination = [.home: homeTab, .library: libraryTab, .recap: recapTab, .search: searchTab]
        tabs = [homeTab, libraryTab, recapTab, searchTab]
        selectedTab = homeTab
    }

    private static func tab(_ place: FlaccySidebarOutline.Place, showing stack: @escaping () -> UIViewController) -> UITab {
        UITab(title: place.title, image: UIImage(systemName: place.symbol), identifier: place.id) { _ in stack() }
    }

    /// The iPad's tabs: the iPhone's four with the Library as a group of its
    /// pivots, plus the sidebar-only Playlists and Discover sections.
    private func configurePadTabs() {
        let sidebarModel = PadSidebar(tabs: self)
        padSidebar = sidebarModel
        library.onSegmentChange = { [weak sidebarModel] segment in sidebarModel?.libraryDidSwitch(to: segment) }
        sidebarModel.onShowsPivotsChange = { [weak library] shows in library?.setSegmentPickerHidden(shows) }
        registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (controller: AppTabBarController, _) in
            controller.padSidebar?.notifyPivotPlacement()
        }
        mode = .tabSidebar
        delegate = sidebarModel
        sidebar.delegate = sidebarModel
        let homeTab = Self.tab(FlaccySidebarOutline.home) { [homeNavigation] in homeNavigation }
        let recapTab = Self.tab(FlaccySidebarOutline.recap) { [recapNavigation] in recapNavigation }
        let searchTab = UISearchTab { [searchNavigation] _ in searchNavigation }
        tabsByDestination = [.home: homeTab, .library: sidebarModel.libraryGroup, .recap: recapTab, .search: searchTab]
        let primary = [homeTab, sidebarModel.libraryGroup, recapTab, searchTab]
        sidebarModel.setPrimaryTabs(primary)
        tabs = primary + [sidebarModel.playlistsGroup, sidebarModel.discoverGroup]
        selectedTab = homeTab
    }

    var selectedNavigation: UINavigationController {
        selectedViewController as? UINavigationController ?? libraryNavigation
    }

    func show(_ destination: Destination) {
        if destination == .library, let pivot = padSidebar?.pivotTab(for: library.viewModel.currentSegment) {
            selectedTab = pivot
            return
        }
        guard let tab = tabsByDestination[destination] else { return }
        selectedTab = tab
    }

    /// Opens one of the Library's pivots at the top of its stack: the
    /// sidebar's own destination on an iPad, the segment in the Library tab
    /// everywhere else.
    func showLibrary(_ segment: LibraryViewModel.Segment) {
        if let pivot = padSidebar?.pivotTab(for: segment) {
            selectedTab = pivot
        } else {
            show(.library)
        }
        libraryNavigation.popToRootViewController(animated: false)
        library.select(segment: segment)
    }

    /// Pushes onto the selected tab's stack, the one place any screen that
    /// came from somewhere without a navigation controller lands.
    func pushOnSelected(_ viewController: UIViewController) {
        selectedNavigation.pushViewController(viewController, animated: true)
    }

    /// Opens the Library with its Recently Added pivot, from Home's "See All".
    func showRecentlyAddedInLibrary() {
        show(.library)
        library.showRecentlyAdded()
    }

    /// Shows or removes the mini player in the system's tab accessory. Before
    /// iOS 26, and wherever the bar runs down a side edge, the player
    /// container's own floating dock does this job.
    func updateMiniPlayer(track: Track?, isPlaying: Bool) {
        lastMiniPlayerTrack = track
        lastMiniPlayerIsPlaying = isPlaying
        guard #available(iOS 26.0, *) else { return }
        guard let track, !suppressesMiniPlayer, usesSystemMiniPlayerAccessory else {
            if bottomAccessory != nil {
                setBottomAccessory(nil, animated: true)
                lastHadAccessory = false
                lastAccessoryContentSize = .zero
                onAccessoryLayoutChange?()
            }
            return
        }
        accessoryMiniPlayer.configure(with: track, isPlaying: isPlaying)
        if bottomAccessory == nil {
            setBottomAccessory(UITabAccessory(contentView: accessoryMiniPlayer), animated: true)
            onAccessoryLayoutChange?()
            #if DEBUG
            AccessoryMorphProbe.shared?.watch(accessoryMiniPlayer.morphProbeParts)
            #endif
        }
    }

    /// The accessory's frame in `space`, or nil when there is none on screen.
    func accessoryFrame(in space: UIView) -> CGRect? {
        guard #available(iOS 26.0, *), let accessory = bottomAccessory else { return nil }
        let content = accessory.contentView
        guard content.window != nil, content.bounds.height > 0 else { return nil }
        return content.convert(content.bounds, to: space)
    }

    func setAccessoryHandedOff(_ handedOff: Bool) {
        accessoryMiniPlayer.alpha = handedOff ? 0 : 1
    }

    /// What the tab bar takes from `space`'s edges, wherever it sits: its height
    /// along the bottom, its width down a side. Nothing while it is hidden or
    /// has not been laid out. Used by the floating dock before iOS 26.
    func barObstruction(in space: UIView, safeArea: UIEdgeInsets) -> UIEdgeInsets {
        guard !tabBar.isHidden, tabBar.window != nil, tabBar.bounds.width > 0 else { return .zero }
        let frame = tabBar.convert(tabBar.bounds, to: space)
        let bounds = space.bounds
        guard frame.height <= frame.width else {
            if frame.midX < bounds.midX { return UIEdgeInsets(top: 0, left: max(frame.maxX, 0), bottom: 0, right: 0) }
            return UIEdgeInsets(top: 0, left: 0, bottom: 0, right: max(bounds.maxX - frame.minX, 0))
        }
        guard frame.midY > bounds.midY else { return .zero }
        return UIEdgeInsets(top: 0, left: 0, bottom: max(bounds.maxY - frame.minY - safeArea.bottom, 0), right: 0)
    }
}

extension AppTabBarController: UIContextMenuInteractionDelegate {

    /// A touch way back to the Now Playing column after it was hidden: a long
    /// press on the mini player offers it whenever the window has room.
    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let root = parent as? RootContainerViewController, root.canShowPlayerColumn, !root.showsPlayerColumn else {
            return nil
        }
        return UIContextMenuConfiguration(actionProvider: { [weak root] _ in
            UIMenu(children: [
                UIAction(title: String(localized: "Now Playing Column"), image: UIImage(systemName: "sidebar.trailing")) { _ in
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    root?.giveColumnTheTurn()
                },
            ])
        })
    }
}


/// The launch screen's own look, held over the window while the tabs are visited
/// once for the first time.
private final class LaunchCoverView: UIView {

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .systemBackground
        let icon = UIImageView(image: UIImage(
            systemName: "waveform.circle.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 64, weight: .thin)
        ))
        icon.tintColor = .systemBlue
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false
        let label = UILabel()
        label.text = "flaccy"
        label.font = .boldSystemFont(ofSize: 28)
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        addSubview(label)
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.widthAnchor.constraint(equalToConstant: 64),
            icon.heightAnchor.constraint(equalToConstant: 64),
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -43),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
