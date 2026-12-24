import FlaccyCore
import MidgarBoardUI
import MidgarCore
import QuartzCore
import UIKit

/// The root navigation: Home, Library, Discover, Recap and Search, with the mini
/// player riding above the tab bar. On an iPad the same tabs grow into a sidebar
/// (`PadSidebar`). Every screen that used to push onto the Library's stack now
/// pushes onto the stack of whichever tab is selected.
final class AppTabBarController: UITabBarController {

    enum Destination: String, CaseIterable {
        case home
        case library
        case discover
        case recap
        case search
    }

    let library = LibraryViewController()
    let home: HomeViewController
    let discover = DiscoverViewController()
    let recapController = ChartsViewController()
    let search: SearchViewController

    let homeNavigation: UINavigationController
    let libraryNavigation: UINavigationController
    let discoverNavigation: UINavigationController
    let recapNavigation: UINavigationController
    let searchNavigation: UINavigationController

    var onMiniPlayerTap: (() -> Void)?

    /// Puts away what covers the tabs, the full player and the iPhone's sidebar,
    /// for a page the app opens by itself.
    var onUncover: (() -> Void)?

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

    /// The room the card offering another device's music takes above the mini player, so the last rows of a page scroll clear
    /// of it.
    var offerClearance: CGFloat = 0 {
        didSet {
            guard offerClearance != oldValue else { return }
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

    /// Whether the system draws the accessory light or dark right now, which goes by what lies under its glass and not
    /// by the phone's appearance alone.
    var accessoryStyle: UIUserInterfaceStyle { accessoryMiniPlayer.traitCollection.userInterfaceStyle }

    /// The pages on screen that are dark in every appearance.
    private let darkPages = NSHashTable<UIViewController>.weakObjects()

    /// The look the bars are given: dark over a page that is dark in every appearance, else the phone's own.
    private(set) var barsStyle = UIUserInterfaceStyle.unspecified {
        didSet { if barsStyle != oldValue { onBarsStyleChange?() } }
    }

    /// Fired when that look changes, for a card that floats over the pages beside the bars.
    var onBarsStyleChange: (() -> Void)?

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
        discoverNavigation = UINavigationController(rootViewController: discover)
        recapNavigation = UINavigationController(rootViewController: recapController)
        searchNavigation = UINavigationController(rootViewController: search)
        super.init(nibName: nil, bundle: nil)

        homeNavigation.navigationBar.prefersLargeTitles = true
        libraryNavigation.navigationBar.prefersLargeTitles = false
        discoverNavigation.navigationBar.prefersLargeTitles = true
        recapNavigation.navigationBar.prefersLargeTitles = false
        searchNavigation.navigationBar.prefersLargeTitles = true
        home.tabController = self
        if UIDevice.current.userInterfaceIdiom == .pad || Self.forcesPadTabs { // duo-audit:ignore the sidebar tab set is iPad policy: UIKit offers an iPhone no sidebar, the Duo's inner display included (27.1, measured)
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
    static var isShowingLaunchLoading = false
    private var loadingWindow: UIWindow?
    private var loadingController: LaunchLoadingController?
    private var displayWarmupBegan: CFTimeInterval = 0

    /// Shows the branded loading screen over the window and visits every tab once
    /// behind it before Home's first frame is allowed up. UIKit builds a tab's
    /// first frame from scratch — its cells, bar material and layer tree — and
    /// that work only happens when the tab is first put on screen; doing it under
    /// the loading screen keeps every later first visit smooth while the loading
    /// animation runs on the render server. The loading screen then fades into
    /// Home once its first frame is ready.
    func beginDisplayWarmup(in window: UIWindow) {
        guard padSidebar == nil, Self.shouldWarmDisplay, loadingWindow == nil else { return }
        let bounds = CGRect(origin: .zero, size: window.bounds.size)
        search.loadViewIfNeeded()
        search.view.frame = bounds
        recapController.loadViewIfNeeded()
        recapController.prewarmForDisplay()
        recapController.view.frame = bounds
        let controller = LaunchLoadingController()
        if let scene = window.windowScene {
            let overlay = UIWindow(windowScene: scene)
            overlay.frame = window.bounds
            overlay.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 1)
            overlay.overrideUserInterfaceStyle = window.overrideUserInterfaceStyle
            overlay.rootViewController = controller
            overlay.isHidden = false
            loadingWindow = overlay
            Self.isShowingLaunchLoading = true
        }
        loadingController = controller
        displayWarmupBegan = CACurrentMediaTime()
        Self.isWarmingTabsForDisplay = true
        Task { @MainActor [weak self] in await self?.runDisplayWarmup() }
    }

    func activateLaunchLoadingWindow() {
        loadingWindow?.makeKey()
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
            await finishDisplayWarmup()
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
        await finishDisplayWarmup()
    }

    private func showForWarmup(_ tab: UITab) async {
        UIView.performWithoutAnimation { selectedTab = tab }
        await settleWarmupTab()
    }

    private func settleWarmupTab() async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(16))
    }

    private func finishDisplayWarmup() async {
        guard Self.isWarmingTabsForDisplay else { return }
        Self.isWarmingTabsForDisplay = false
        let warmed = Int((CACurrentMediaTime() - displayWarmupBegan) * 1000)
        MidgarLog.info("Tabs warmed for their first visit in \(warmed) ms", category: .performance)
        NotificationCenter.default.post(name: HomeLaunchGate.displayWarmupDidFinish, object: nil)
        _ = await home.firstFrameReady.wait(timeout: .milliseconds(1600))
        if let controller = loadingController {
            await controller.fadeOut()
        }
        view.window?.makeKey()
        loadingWindow?.isHidden = true
        loadingWindow?.rootViewController = nil
        loadingWindow = nil
        loadingController = nil
        Self.isShowingLaunchLoading = false
        let elapsed = Int((CACurrentMediaTime() - displayWarmupBegan) * 1000)
        MidgarLog.info("Launch loading finished in \(elapsed) ms", category: .performance)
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
        dressBars()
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

    /// Keeps the tab bar and the small player dark for as long as a page that is dark in every appearance lies under
    /// them. The glass follows what passes under it, and in light mode one bright card on such a page turned it light for
    /// good: pale grey behind white symbols, or black symbols on dark glass.
    func keepBarsDark(_ dark: Bool, for page: UIViewController) {
        if dark { darkPages.add(page) } else { darkPages.remove(page) }
        dressBars()
    }

    /// Gives the bars the look the pages on screen ask for. The system builds them anew when the sidebar comes or goes and
    /// when the window changes, so this is asked again on every layout pass.
    func dressBars() {
        letGoOfPagesTakenAway()
        guard #available(iOS 26.0, *) else { return }
        let pages = [selectedViewController, homeNavigation, libraryNavigation, recapNavigation, searchNavigation]
        let style: UIUserInterfaceStyle = darkPages.allObjects.isEmpty ? .unspecified : .dark
        let bars = Self.bars(in: view, around: pages.compactMap { $0?.viewIfLoaded }, sparingSidebar: padSidebar != nil)
        for bar in bars where bar.overrideUserInterfaceStyle != style {
            bar.overrideUserInterfaceStyle = style
        }
        barsStyle = style
    }

    /// A dark page taken off its stack while its tab was out of sight hears that it appears once the tab is back, and never
    /// that it goes: the light page in its place would keep white buttons on white.
    private func letGoOfPagesTakenAway() {
        for page in darkPages.allObjects where !page.isOnTopOfItsStack { page.setBarsDark(false) }
    }

    /// What the glass of the bars takes its style from: the system's own views beside the pages, and nothing as long as no
    /// page lies in `view`. A tab bar inside one can be dressed too, but then only its symbols and words follow. An iPad
    /// keeps its sidebar in the same place, which stays as it is: a surface that large is not to flip with every page.
    static func bars(in view: UIView, around pages: [UIView], sparingSidebar: Bool) -> [UIView] {
        let holdsPage = { (candidate: UIView) in pages.contains { $0.isDescendant(of: candidate) } }
        guard view.subviews.contains(where: holdsPage) else { return [] }
        let containers = view.subviews.filter { !holdsPage($0) }
        guard sparingSidebar else { return containers }
        return containers.flatMap { container in
            container.subviews.filter { $0.bounds.height < container.bounds.height / 2 }
        }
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
    /// rows stay clear of the dock too. Nothing is added for the dock while the
    /// system's tab accessory carries the player, because that reserves its own
    /// space.
    private func applyDockClearance() {
        let dock = usesSystemMiniPlayerAccessory ? 0 : dockClearance
        let barAlongBottom = traitCollection.userInterfaceIdiom == .phone || traitCollection.horizontalSizeClass == .compact // duo-audit:ignore runs only before iOS 26, which no iPhone Duo has
        let own = barAlongBottom ? 0 : dock
        let perTab = dock - own + offerClearance
        if additionalSafeAreaInsets.bottom != own { additionalSafeAreaInsets.bottom = own }
        for child in children where child.additionalSafeAreaInsets.bottom != perTab {
            child.additionalSafeAreaInsets.bottom = perTab
        }
    }

    private func configureTabs() {
        mode = .tabBar
        let homeTab = Self.tab(FlaccySidebarOutline.home) { [homeNavigation] in homeNavigation }
        let libraryTab = Self.tab(FlaccySidebarOutline.library) { [libraryNavigation] in libraryNavigation }
        let discoverTab = Self.tab(FlaccySidebarOutline.discover) { [discoverNavigation] in discoverNavigation }
        let recapTab = Self.tab(FlaccySidebarOutline.recap) { [recapNavigation] in recapNavigation }
        let searchTab = Self.searchTab { [searchNavigation] in searchNavigation }
        tabsByDestination = [.home: homeTab, .library: libraryTab, .discover: discoverTab, .recap: recapTab, .search: searchTab]
        tabs = [homeTab, libraryTab, discoverTab, recapTab, searchTab]
        selectedTab = homeTab
    }

    /// Debug launches only: `FLACCY_PAD_TABS=1` gives an iPhone the iPad's tab set, so the
    /// Library's tab group can be driven on an iOS the iPads here no longer run.
    private static var forcesPadTabs: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["FLACCY_PAD_TABS"] == "1"
        #else
        false
        #endif
    }

    private static func tab(_ place: FlaccySidebarOutline.Place, showing stack: @escaping () -> UIViewController) -> UITab {
        UITab(title: place.title, image: UIImage(systemName: place.symbol), identifier: place.id) { _ in stack() }
    }

    /// Named by the app, since the system names its own search tab in English for a language it does not speak itself, such
    /// as Icelandic.
    private static func searchTab(showing stack: @escaping () -> UIViewController) -> UISearchTab {
        let tab = UISearchTab { _ in stack() }
        tab.title = FlaccySidebarOutline.search.title
        return tab
    }

    /// The iPad's tabs: the iPhone's five with the Library as a group of its
    /// pivots, plus the sidebar-only Playlists and Explore sections.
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
        if !StorePicture.isBeingTaken { sidebar.bottomBarView = MidgarBugBoard.sidebarFoot() }
        let homeTab = Self.tab(FlaccySidebarOutline.home) { [homeNavigation] in homeNavigation }
        let discoverTab = Self.tab(FlaccySidebarOutline.discover) { [discoverNavigation] in discoverNavigation }
        let recapTab = Self.tab(FlaccySidebarOutline.recap) { [recapNavigation] in recapNavigation }
        let searchTab = Self.searchTab { [searchNavigation] in searchNavigation }
        tabsByDestination = [
            .home: homeTab, .library: sidebarModel.libraryGroup, .discover: discoverTab, .recap: recapTab, .search: searchTab,
        ]
        let primary = [homeTab, sidebarModel.libraryGroup, discoverTab, recapTab, searchTab]
        sidebarModel.setPrimaryTabs(primary)
        sidebarModel.libraryDidSwitch(to: library.viewModel.currentSegment)
        tabs = primary + [sidebarModel.playlistsGroup, sidebarModel.exploreGroup]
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

    /// How much of the mini player the accessory shows while the player opens out of it or closes into it.
    func setAccessoryPresence(_ presence: CGFloat) {
        accessoryMiniPlayer.alpha = presence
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
