import FlaccyCore
import UIKit
import MidgarBoardUI
import MidgarCore
import MidgarOffers
import MidgarPortal
import MidgarUI

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {

    var window: UIWindow?
    private lazy var playerContainer = PlayerContainerViewController()
    private var floatingLyrics: FloatingLyricsDoor?
    private var tabController: AppTabBarController?
    private var rootController: RootContainerViewController?
    private var deferredPaywallObserver: NSObjectProtocol?
    private var mergePresenter: ServerMergePresenter?
    private var movePresenter: ServerMovePresenter?
    private var joinAlert: ServerJoinAlert?
    private var commandTarget: AppCommandTarget?
    private var sidebar: FlaccySidebar?
    private var cardDock: FloatingCardDock?
    private var audioFileDrop: AudioFileDrop?
    private var openedAudioFiles: OpenedAudioFiles?
    private let folderPoller = LibraryFolderPoller()

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }
        guard LibraryGate.shared.open() else {
            ClosedLibraryScene.take(windowScene, from: self, session: session, options: connectionOptions)
            return
        }

        #if DEBUG && targetEnvironment(simulator)
        ScreenshotSeeder.seedIfRequested()
        #endif

        let window = UIWindow(windowScene: windowScene)

        let tabs = AppTabBarController()
        self.tabController = tabs
        connectPlayer(to: tabs)

        let rootVC = RootContainerViewController(content: tabs, player: playerContainer)
        self.rootController = rootVC
        rootVC.onSplitChange = { [weak tabs] isSplit in tabs?.suppressesMiniPlayer = isSplit }

        AppTheme.shared.prepare()
        AppTheme.shared.dress(window)
        #if DEBUG && targetEnvironment(simulator)
        window.rootViewController = DebugWindowFrame.wrapIfRequested(rootVC)
        #else
        window.rootViewController = rootVC
        #endif
        tabs.beginDisplayWarmup(in: window)
        window.makeKeyAndVisible()
        tabs.activateLaunchLoadingWindow()
        tabs.library.adoptDebutHost(rootVC.view)
        self.window = window
        installSidebar(root: rootVC, tabs: tabs)
        floatingLyrics = FloatingLyricsDoor(window: window, player: playerContainer)
        mergePresenter = ServerMergePresenter(window: window)
        movePresenter = ServerMovePresenter(window: window)
        let commands = AppCommandTarget(window: window, tabs: tabs, player: playerContainer, root: rootVC)
        commands.becomeCurrent()
        commandTarget = commands
        let fileDrop = AudioFileDrop(library: tabs.library, host: rootVC.view)
        rootVC.view.addInteraction(UIDropInteraction(delegate: fileDrop))
        audioFileDrop = fileDrop
        openedAudioFiles = OpenedAudioFiles(library: tabs.library, host: rootVC.view)
        RemoteLaunch.start()
        installPlayOnNotices(in: window)
        joinAlert = ServerJoinAlert(window: window)
        joinAlert?.start()
        installFloatingCards(root: rootVC, tabs: tabs)
        #if DEBUG
        RemoteExercise.runIfRequested()
        RemoteStreamDrill.runIfRequested()
        ServerSyncExercise.runIfRequested()
        ServerSyncReseedExercise.runIfRequested()
        ServerMoveExercise.runIfRequested()
        PlayOnExercise.screen = playerContainer
        PlayOnExercise.runIfRequested()
        VolumeExercise.runIfRequested(player: playerContainer)
        #if targetEnvironment(simulator)
        LocalMusicRemovalExercise.runIfRequested()
        #endif
        RemoteShot.runIfRequested(tabs: tabs)
        FlaccyServerShot.runIfRequested(tabs: tabs)
        PaywallShot.runIfRequested(in: window)
        SampleExercise.runIfRequested()
        SecondLookExercise.runIfRequested()
        ReexportExercise.runIfRequested()
        NewMixShot.runIfRequested(tabs: tabs, player: playerContainer)
        WatchSyncExercise.runIfRequested()
        LibraryWalkExercise.runIfRequested(window: window, tabs: tabs, player: playerContainer)
        PerfWalkExercise.runIfRequested(window: window, tabs: tabs, player: playerContainer)
        TransitionWalkExercise.runIfRequested(tabs: tabs, player: playerContainer)
        DiscoverScrollExercise.runIfRequested(tabs: tabs)
        PreviewsExercise.runIfRequested(window: window, tabs: tabs, player: playerContainer)
        RecapOpenExercise.runIfRequested(tabs: tabs)
        RecapNotificationExercise.runIfRequested()
        YearInMusicExercise.runIfRequested(tabs: tabs)
        ColumnExercise.runIfRequested(tabs: tabs, player: playerContainer)
        TabGroupExercise.runIfRequested(tabs: tabs)
        NowPlayingBottomRowExercise.runIfRequested(player: playerContainer)
        PlayerPagesExercise.runIfRequested(player: playerContainer)
        PlayerWaterExercise.runIfRequested(player: playerContainer)
        LibraryHeaderShot.runIfRequested(tabs: tabs)
        WatchRemoteExercise.runIfRequested()
        EqualizerExercise.runIfRequested()
        SongVolumeExercise.runIfRequested()
        SeekExercise.runIfRequested()
        FloatingLyricsExercise.runIfRequested()
        TrackInfoExercise.runIfRequested()
        SmartPlaylistExercise.runIfRequested()
        GenresExercise.runIfRequested()
        ArtistPageExercise.runIfRequested(tabs: tabs)
        SoundCheckExercise.runIfRequested()
        WidgetsExercise.runIfRequested(tabs: tabs, player: playerContainer)
        IntentsExercise.runIfRequested()
        InterruptionExercise.runIfRequested()
        LyricShareExercise.runIfRequested()
        LyricsMeaningExercise.runIfRequested()
        PlaylistMakerExercise.runIfRequested()
        EqualizerDescribeExercise.runIfRequested()
        PlaylistCoverExercise.runIfRequested(window: window)
        PlaylistPageExercise.runIfRequested(window: window)
        SearchMenuExercise.runIfRequested(tabs: tabs)
        LibrarySearchExercise.runIfRequested(tabs: tabs)
        EqualizerShots.runIfRequested(in: window)
        MidgarPassDoor.rehearse()
        ThemeExercise.runIfRequested()
        openDebugFilesIfRequested()
        #endif
        #if DEBUG && targetEnvironment(simulator)
        DemoRouter.runIfRequested(window: window, tabs: tabs, player: playerContainer)
        if let id = ProcessInfo.processInfo.environment["FLACCY_LINK_ID"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                let link = FlaccyLink(kind: .song, id: id)
                self?.openFlaccyLink(link)
            }
        }
        #endif

        NotificationCenter.default.addObserver(
            self, selector: #selector(trackDidChange), name: AudioPlayer.trackDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(playbackStateDidChange), name: AudioPlayer.playbackStateDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleQueueTapped), name: MiniPlayerView.queueTapped, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handlePaywallRequired), name: PurchaseManager.paywallRequired, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(entitlementsDidLoad), name: PurchaseManager.entitlementsDidLoad, object: nil
        )
        TrialReminderPrompt.observeOpportunities()
        NotificationCenter.default.addObserver(
            self, selector: #selector(handlePlaybackUnavailable(_:)), name: RemoteAvailability.playbackUnavailable, object: nil
        )
        #if DEBUG
        if let link = FlaccyServerShot.driveLink {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.openServerLink(link) }
        }
        #endif
        let launchLinks = connectionOptions.urlContexts.map(\.url) + connectionOptions.userActivities.compactMap(\.webpageURL)
        if !launchLinks.isEmpty {
            DispatchQueue.main.async { [weak self] in self?.open(launchLinks) }
        } else {
            ShowcaseFlow.presentIfNeeded(over: rootVC) { [weak self, weak rootVC, weak tabs] outcome in
                guard let rootVC, let tabs else { return }
                if outcome == .wantsPlans {
                    self?.handlePaywallRequired()
                } else {
                    WelcomeFlow.presentIfNeeded(over: rootVC, tabs: tabs, animated: outcome == .closed)
                }
            }
        }
        MidgarBugBoard.handle(connectionOptions)
        connectionOptions.userActivities.forEach { PlayOnHandoff.shared.take($0) }
    }

    /// The one quick action on the app's Home Screen icon opens the bug board.
    func windowScene(
        _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(MidgarBugBoard.handle(shortcutItem))
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        open(URLContexts.map(\.url))
    }

    #if DEBUG
    /// `FLACCY_OPEN_FILES=a.flac|Inbox/b.flac` hands those files over two seconds after launch, the way another app
    /// would; a path without a leading slash is read under the library folder, so a file copied into the container's
    /// `Documents/Inbox` arrives exactly as a share sheet delivers it.
    private func openDebugFilesIfRequested() {
        guard let paths = ProcessInfo.processInfo.environment["FLACCY_OPEN_FILES"] else { return }
        let urls = paths.split(separator: "|").map { path -> URL in
            path.hasPrefix("/") ? URL(fileURLWithPath: String(path)) : LibraryPaths.root.appendingPathComponent(String(path))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.open(urls) }
    }
    #endif

    /// Songs handed over as files are imported and played together, a playlist opens as one of the library's own, and
    /// every link keeps its own route.
    private func open(_ urls: [URL]) {
        urls.filter { !$0.isFileURL }.forEach(route)
        openedAudioFiles?.open(urls.filter(\.isFileURL))
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        guard !PlayOnHandoff.shared.take(userActivity), userActivity.activityType == NSUserActivityTypeBrowsingWeb,
              let url = userActivity.webpageURL
        else { return }
        route(url)
    }

    /// A widget tap lands on what the widget showed, `flaccy://discover` on Discover, and a flaccy.link page on its song
    /// or album inside the app, and a friend's pass or gift opens as the letter it is; every other link keeps its own route.
    private func route(_ url: URL) {
        sidebar?.leave()
        if MidgarPassDoor.open(url) {
            MidgarLog.info("Opened a friend's pass or gift", category: .ui)
        } else if let widgetRoute = WidgetRoute(url: url) {
            guard let tabs = tabController else { return }
            Task { await WidgetRouteOpener.open(widgetRoute, tabs: tabs, player: playerContainer) }
        } else if DiscoverLink.matches(url) {
            openDiscover()
        } else if let link = FlaccyLink(url: url) {
            openFlaccyLink(link)
        } else {
            openServerLink(url)
        }
    }

    /// Shows the top of Discover, where the day's album is.
    private func openDiscover() {
        guard let tabs = tabController else { return }
        MidgarLog.info("Opened a link to Discover", category: .ui)
        playerContainer.collapseIfExpanded()
        tabs.show(.discover)
        tabs.discoverNavigation.popToRootViewController(animated: false)
    }

    /// Shows the page someone sent: the cover, the services, and a Play row
    /// when the song or album is already in this library.
    private func openFlaccyLink(_ link: FlaccyLink) {
        Task { @MainActor in
            switch await FlaccyLinkService.shared.load(link) {
            case .found(let entity):
                present(link: link, entity: entity)
            case .missing, .unreachable:
                guard let top = TrialRunwayPresenter.topmostViewController(in: window) else { return }
                ToastView.show(String(localized: "Couldn’t open this link. Check your connection and try again."), in: top.view, style: .error)
            }
        }
    }

    private func present(link: FlaccyLink, entity: FlaccyLinkEntity) {
        guard let top = TrialRunwayPresenter.topmostViewController(in: window) else { return }
        let content = FlaccyShareContent.opened(link: link, entity: entity)
        let nav = UINavigationController(rootViewController: StreamingLinksViewController(content: content))
        nav.modalPresentationStyle = .pageSheet
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        top.present(nav, animated: true)
    }

    @objc private func handlePlaybackUnavailable(_ notification: Notification) {
        guard let message = notification.userInfo?[RemoteAvailability.messageKey] as? String,
              let top = TrialRunwayPresenter.topmostViewController(in: window) else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        ToastView.show(message, in: top.view, style: .error)
    }

    /// Opens the Add Flaccy Server or Add Server sheet filled in from a `flaccy://server` link, without connecting; any other
    /// link is left alone.
    private func openServerLink(_ url: URL) {
        guard let parsed = ParsedServerLink(url: url), let top = TrialRunwayPresenter.topmostViewController(in: window) else { return }
        switch parsed {
        case .flaccyServer(let link):
            MidgarLog.info("Opened a Flaccy Server link for \(link.name ?? link.baseURL.host() ?? "a server")", category: .ui)
            AddFlaccyServerViewController.present(from: top, link: link)
        case .subsonic(let link):
            MidgarLog.info("Opened a server link for \(link.name ?? "a server")", category: .ui)
            AddServerViewController.present(from: top, servers: RemoteServersViewModel(), link: link)
        }
    }

    /// Shows what Play On says (music arriving, a move that failed) as a toast over whatever is on screen, sheets included.
    private func installPlayOnNotices(in window: UIWindow) {
        PlayOnService.shared.present = { [weak window] message, style in
            guard let window else { return }
            let toast: ToastView.Style = switch style {
            case .info: .info
            case .success: .success
            case .error: .error
            }
            ToastView.show(message, in: window, style: toast)
        }
    }

    /// The card over the mini player: the preview that is on, or the music another device plays while this one is quiet.
    private func installFloatingCards(root: RootContainerViewController, tabs: AppTabBarController) {
        let dock = FloatingCardDock(root: root, tabs: tabs, player: playerContainer)
        dock.install()
        root.onLayout = { [weak dock] in dock?.place() }
        cardDock = dock
    }

    /// The iPhone's sidebar over the first screen of each tab, built a second after the window shows; an iPad has
    /// `PadSidebar` instead.
    private func installSidebar(root: RootContainerViewController, tabs: AppTabBarController) {
        guard tabs.padSidebar == nil else { return }
        let sidebar = FlaccySidebar(root: root, tabs: tabs, player: playerContainer)
        sidebar.install()
        self.sidebar = sidebar
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak sidebar] in sidebar?.warm() }
    }

    /// Wires the mini player to the tab controller: pushes land on the selected
    /// tab, and the dock either lives in the system's tab accessory (iOS 26) or
    /// floats just above the tab bar.
    private func connectPlayer(to tabs: AppTabBarController) {
        playerContainer.onRequestPush = { [weak tabs] viewController in
            tabs?.pushOnSelected(viewController)
        }
        tabs.onMiniPlayerTap = { [weak playerContainer] in playerContainer?.expand() }
        tabs.onUncover = { [weak self] in
            self?.sidebar?.leave()
            self?.playerContainer.collapseIfExpanded()
        }
        playerContainer.dockObstruction = { [weak self, weak tabs] in
            guard let tabs, let space = self?.playerContainer.view else { return .zero }
            return tabs.barObstruction(in: space, safeArea: space.safeAreaInsets)
        }
        guard #available(iOS 26.0, *) else { return }
        playerContainer.externalDockFrame = { [weak self, weak tabs] in
            guard let space = self?.playerContainer.view else { return nil }
            return tabs?.accessoryFrame(in: space)
        }
        playerContainer.externalDockPresent = { [weak tabs] in
            tabs?.hasBottomAccessory ?? false
        }
        playerContainer.externalDockIsInline = { [weak tabs] in
            tabs?.accessoryIsInline ?? false
        }
        playerContainer.externalDockStyle = { [weak tabs] in
            tabs?.accessoryStyle ?? .unspecified
        }
        tabs.onAccessoryLayoutChange = { [weak self, weak playerContainer] in
            playerContainer?.refreshExternalDock()
            self?.cardDock?.place(animated: true)
        }
        playerContainer.onExternalDockPresence = { [weak tabs] presence in
            tabs?.setAccessoryPresence(presence)
        }
    }

    /// The single place the paywall is presented from. A Debut on screen wins:
    /// the request waits for it to leave and is then presented exactly once.
    @objc private func handlePaywallRequired() {
        sidebar?.leave()
        guard let top = TrialRunwayPresenter.topmostViewController(in: window) else { return }
        guard !(top is PaywallViewController) else { return }
        if let library = TrialRunwayPresenter.library(in: window), library.debutOwnsScreen {
            deferPaywallUntilDebutLeaves()
            return
        }
        PaywallViewController.presentSheet(from: top)
    }

    private func deferPaywallUntilDebutLeaves() {
        guard deferredPaywallObserver == nil else { return }
        MidgarLog.info("Paywall deferred until the Debut leaves the screen", category: .purchases)
        deferredPaywallObserver = NotificationCenter.default.addObserver(
            forName: LibraryViewController.debutDidLeaveScreen, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let observer = self.deferredPaywallObserver {
                    NotificationCenter.default.removeObserver(observer)
                    self.deferredPaywallObserver = nil
                }
                self.handlePaywallRequired()
            }
        }
    }

    @objc private func entitlementsDidLoad() {
        TrialRunwayPresenter.refresh(in: window)
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        folderPoller.stop()
        FloatingLyrics.shared.appWasLeft()
        ServerSyncLifecycle.shared.enteredBackground()
        ServerSyncBackgroundRefresh.schedule()
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        commandTarget?.becomeCurrent()
        AppTheme.shared.reloadLibrary()
        folderPoller.start()
        FloatingLyrics.shared.appCameBack()
        TrialRunwayPresenter.refresh(in: window)
        ServerSyncLifecycle.shared.becameActive()
        RemoteLaunch.becameActive()
        WatchSyncService.shared.resumeIfNeeded()
        MidgarPassDoor.presentInvitation()
        Task { await FlaccyModelRegion.refresh() }
        Task {
            await RecapNotificationScheduler.shared.refreshSchedule()
        }
    }

    /// A move between the Duo's displays reaches the scene before the window
    /// takes its new size; the old picture is dissolved out over the new
    /// layout instead of the phone-shaped one waiting there.
    @available(iOS 26.0, *)
    func windowScene(
        _ windowScene: UIWindowScene, didUpdateEffectiveGeometry previousEffectiveGeometry: UIWindowScene.Geometry
    ) {
        guard !windowScene.effectiveGeometry.isInteractivelyResizing else { return }
        MidgarDisplayMove.perform(in: window)
    }

    @objc private func handleQueueTapped() {
        playerContainer.expandShowingQueue()
    }

    @objc private func trackDidChange() {
        updateMiniPlayer()
    }

    @objc private func playbackStateDidChange() {
        updateMiniPlayer()
    }

    private func updateMiniPlayer() {
        let player = AudioPlayer.shared
        playerContainer.syncDock(track: player.currentTrack, isPlaying: player.isPlaying)
        tabController?.updateMiniPlayer(track: player.currentTrack, isPlaying: player.isPlaying)
        rootController?.setHasCurrentTrack(player.currentTrack != nil)
    }
}

/// Root container. Under 840 pt it is the library with the player overlay
/// morphing over it; at 840 x 560 pt and up, once something is playing, it is
/// two panes, the library stack beside Now Playing, each ending at the fold
/// when there is one. Until the first song, and again once the queue empties,
/// the library has the whole window, so an iPhone Duo opened on a new library
/// shows Home and its way in rather than half a screen of empty player.
/// On an iPad Now Playing is instead a column over the trailing edge, there
/// once something is playing and the window leaves the library its room, and
/// gone again when the person hides it; the tabs keep the whole window and
/// their content steps clear of the column through the safe area, so the
/// sidebar still docks. Either pane slides in from the trailing edge and out
/// past it. It also lets the player overlay drive
/// the status bar, so it flips to light content as the dark player expands
/// over the library.
final class RootContainerViewController: UIViewController {
    weak var statusBarSource: UIViewController?

    private let navigation: AppTabBarController
    private let player: PlayerContainerViewController
    private let dimmingView = UIView()
    private var navigationTrailing: NSLayoutConstraint!
    private var navigationWidth: NSLayoutConstraint!
    private var playerLeading: NSLayoutConstraint!
    private var appliedGeometry: AdaptiveLayout.SplitGeometry?
    private var hasCurrentTrack = false
    private(set) var isSplit = false {
        didSet {
            guard isSplit != oldValue else { return }
            onSplitChange?(isSplit)
        }
    }
    var onSplitChange: ((Bool) -> Void)?
    var onLayout: (() -> Void)?
    private var isPlayerFocused = false
    private var isAnimatingColumn = false
    private var resize: (started: CFTimeInterval, target: CGSize)?
    private var sideTurn: AdaptiveLayout.SideTurn = .sidebar
    private var sidebarSteppedBack = false

    override var childForStatusBarStyle: UIViewController? { statusBarSource }

    #if DEBUG && targetEnvironment(simulator)
    override var prefersStatusBarHidden: Bool {
        ProcessInfo.processInfo.environment["FLACCY_HIDE_STATUS_BAR"] == "1"
    }
    #endif

    #if canImport(UIKit, _version: 9127.0.85)
    @available(iOS 27.1, *)
    override var preferredVerticalBarBehavior: UIVerticalBarBehavior {
        isSplit ? .disabled : .automatic
    }
    #endif

    init(content navigation: AppTabBarController, player: PlayerContainerViewController) {
        self.navigation = navigation
        self.player = player
        navigation.view.translatesAutoresizingMaskIntoConstraints = false
        player.view.translatesAutoresizingMaskIntoConstraints = false
        super.init(nibName: nil, bundle: nil)
        statusBarSource = player
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        NotificationCenter.default.addObserver(
            self, selector: #selector(playerColumnSettingDidChange), name: PlayerColumnSetting.didChange, object: nil
        )

        addChild(navigation)
        view.addSubview(navigation.view)
        navigation.didMove(toParent: self)

        dimmingView.backgroundColor = .black
        dimmingView.alpha = 0
        dimmingView.isUserInteractionEnabled = false
        dimmingView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(dimmingView)

        addChild(player)
        view.addSubview(player.view)
        player.didMove(toParent: self)
        player.onMorphProgress = { [weak self] progress in
            self?.dimmingView.alpha = 0.35 * progress
        }
        player.onFocusChange = { [weak self] focused in
            self?.setPlayerFocused(focused)
        }

        navigationTrailing = navigation.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        navigationWidth = navigation.view.widthAnchor.constraint(equalToConstant: 0)
        playerLeading = player.view.leadingAnchor.constraint(equalTo: view.leadingAnchor)

        NSLayoutConstraint.activate([
            navigation.view.topAnchor.constraint(equalTo: view.topAnchor),
            navigation.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            navigation.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            playerLeading,
            player.view.topAnchor.constraint(equalTo: view.topAnchor),
            player.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            player.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            dimmingView.topAnchor.constraint(equalTo: navigation.view.topAnchor),
            dimmingView.leadingAnchor.constraint(equalTo: navigation.view.leadingAnchor),
            dimmingView.trailingAnchor.constraint(equalTo: navigation.view.trailingAnchor),
            dimmingView.bottomAnchor.constraint(equalTo: navigation.view.bottomAnchor),
        ])
        applyCompactLayout()
        raiseDebutAbovePlayer()
        navigation.padSidebar?.onSidebarVisibilityChange = { [weak self] visible in
            self?.sidebarVisibilityDidChange(visible: visible)
        }
    }

    /// The Debut is added to this view while the content loads, before the
    /// player overlay exists; it has to end up above both.
    private func raiseDebutAbovePlayer() {
        guard let debut = view.subviews.first(where: { $0 is LibraryDebutView }) else { return }
        view.bringSubviewToFront(debut)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        resize = (CACurrentMediaTime(), size)
    }

    /// How long a new window size took to be laid out and drawn, from the
    /// moment the system announced it: while that runs, iPadOS shows the old
    /// frame stretched or squeezed into the new one, so a slow resize is what
    /// a person sees as a crushed app.
    private func reportResizeIfLaidOut() {
        guard let resize, view.bounds.size == resize.target else { return }
        self.resize = nil
        DispatchQueue.main.async {
            let milliseconds = Int((CACurrentMediaTime() - resize.started) * 1000)
            MidgarLog.info(
                "Window resized to \(Int(resize.target.width))x\(Int(resize.target.height)), drawn after \(milliseconds) ms",
                category: .performance
            )
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        reportResizeIfLaidOut()
        defer { onLayout?() }
        guard !isAnimatingColumn else { return }
        keepColumnTurnFitting()
        if let geometry = desiredSplitGeometry() {
            guard !isSplit || geometry != appliedGeometry else { return }
            applySplitLayout(geometry)
        } else if isSplit {
            applyCompactLayout()
            returnSidebarIfSteppedBack()
        }
    }

    /// The column's turn holds through a resize: a window that narrows until a
    /// docked sidebar would leave the library too narrow beside the column has
    /// the sidebar step back, as it did when the column took the turn, instead
    /// of three crowded panes.
    private func keepColumnTurnFitting() {
        guard sideTurn == .column, splitStyle == .column, PlayerColumnSetting.isShown, hasCurrentTrack else { return }
        let size = view.bounds.size
        let sidebar = dockedSidebarWidth
        guard sidebar > 0, AdaptiveLayout.usesSplit(size: size, style: .column),
              !AdaptiveLayout.columnFitsBesideSidebar(width: size.width, sidebarWidth: sidebar) else { return }
        setSidebarHidden(true)
        sidebarSteppedBack = true
    }

    private var splitStyle: AdaptiveLayout.SplitStyle {
        AdaptiveLayout.SplitStyle(division: view.divisionRegionFrame)
    }

    /// Where the panes meet for this window, or nil when it stays one pane.
    /// Either style waits for something to play; a column also steps aside
    /// when hidden.
    private func desiredSplitGeometry() -> AdaptiveLayout.SplitGeometry? {
        let size = view.bounds.size
        let style = splitStyle
        let shown = style == .halves || PlayerColumnSetting.isShown
        guard AdaptiveLayout.showsPlayerPane(size: size, style: style, hasTrack: hasCurrentTrack, isShown: shown) else {
            return nil
        }
        if style == .column,
           AdaptiveLayout.columnWaits(width: size.width, sidebarWidth: dockedSidebarWidth, turn: sideTurn) {
            return nil
        }
        return AdaptiveLayout.splitGeometry(width: size.width, division: view.divisionRegionFrame, style: style)
    }

    /// Whether the window could hold the Now Playing column right now, shown or
    /// not, so the controls that show and hide it know when they mean something.
    var canShowPlayerColumn: Bool {
        splitStyle == .column && hasCurrentTrack && AdaptiveLayout.usesSplit(size: view.bounds.size, style: .column)
    }

    /// Whether the Now Playing column is on screen beside the library.
    var showsPlayerColumn: Bool {
        isSplit && splitStyle == .column
    }

    /// The width a docked sidebar takes from the library: how far the tabs'
    /// content is inset on its leading side beyond the window's own inset.
    /// Nothing while the sidebar is hidden or floats over the content.
    private var dockedSidebarWidth: CGFloat {
        guard let content = navigation.selectedViewController?.viewIfLoaded,
              navigation.padSidebar?.showsPivots == true else { return 0 }
        return max(sidebarInset(over: content), 0)
    }

    /// The room a docked sidebar takes from `content` on the physical edge it
    /// is docked, read as the inset the content has beyond the window's own on
    /// that side: the left edge in a left-to-right language, the right one in
    /// Hebrew or Arabic. The Now Playing column insets the other edge.
    private func sidebarInset(over content: UIView) -> CGFloat {
        let contentInsets = content.safeAreaInsets
        let windowInsets = view.safeAreaInsets
        guard isRightToLeft else { return contentInsets.left - windowInsets.left }
        return contentInsets.right - windowInsets.right
    }

    private var isRightToLeft: Bool {
        view.effectiveUserInterfaceLayoutDirection == .rightToLeft
    }

    /// Keeps the library clear of the Now Playing column on the edge the
    /// column stands at, the trailing one: the right in a left-to-right
    /// language, the left in Hebrew or Arabic, where the sidebar docks on the
    /// right.
    private func setColumnInset(_ inset: CGFloat) {
        var insets = navigation.additionalSafeAreaInsets
        insets.left = isRightToLeft ? inset : 0
        insets.right = isRightToLeft ? 0 : inset
        guard insets != navigation.additionalSafeAreaInsets else { return }
        navigation.additionalSafeAreaInsets = insets
    }

    /// The person asked for the Now Playing column, from the mini player, the
    /// menu bar or the keyboard: it takes the turn, and a docked sidebar that
    /// would leave the library too narrow beside it steps back until the
    /// column goes again.
    func giveColumnTheTurn() {
        sideTurn = .column
        if !AdaptiveLayout.columnFitsBesideSidebar(width: view.bounds.width, sidebarWidth: dockedSidebarWidth) {
            setSidebarHidden(true)
            sidebarSteppedBack = true
        }
        PlayerColumnSetting.setShown(true)
        refreshColumn(animated: true)
    }

    /// The sidebar finished coming out or going away. Out, it takes the turn,
    /// and a column that would leave the library too narrow beside it steps
    /// back for the mini player; away, it leaves the column room. The sidebar
    /// stepping back or returning for the column ends up here too, which
    /// changes nothing: the turn it reports is the one it was moved for.
    private func sidebarVisibilityDidChange(visible: Bool) {
        MidgarLog.debug("Sidebar \(visible ? "came out" : "went away"), docked width \(dockedSidebarWidth)", category: .ui)
        if visible {
            sideTurn = .sidebar
            sidebarSteppedBack = false
        }
        refreshColumn(animated: true)
    }

    private func setSidebarHidden(_ hidden: Bool) {
        guard navigation.padSidebar != nil, navigation.sidebar.isHidden != hidden else { return }
        navigation.sidebar.isHidden = hidden
        MidgarLog.debug("Sidebar \(hidden ? "stepped back for" : "came back after") the Now Playing column", category: .ui)
    }

    /// A sidebar that stepped back for the column comes out again once the
    /// column goes, because the person hid it or the queue ran out.
    private func returnSidebarIfSteppedBack() {
        guard sidebarSteppedBack else { return }
        sidebarSteppedBack = false
        sideTurn = .sidebar
        setSidebarHidden(false)
    }

    @objc private func playerColumnSettingDidChange() {
        refreshColumn(animated: true)
    }

    /// Slides the Now Playing pane in from the trailing edge or out past it
    /// when it comes or goes for a reason other than the window's size: the
    /// first song, the queue emptying, or the person showing or hiding an
    /// iPad's column. Halves bring the library to its half as the player
    /// arrives and give it the whole window back as the player leaves.
    private func refreshColumn(animated: Bool) {
        guard view.window != nil, !isAnimatingColumn else {
            view.setNeedsLayout()
            return
        }
        let target = desiredSplitGeometry()
        guard (target != nil) != isSplit else { return }
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            if target == nil { leaveSpread() }
            view.setNeedsLayout()
            view.layoutIfNeeded()
            if !isSplit { returnSidebarIfSteppedBack() }
            return
        }
        let width = view.bounds.width
        isAnimatingColumn = true
        if let target {
            if splitStyle == .halves {
                playerLeading.constant = width
                view.layoutIfNeeded()
            }
            applySplitLayout(target)
            playerLeading.constant = width
            if splitStyle == .column { view.layoutIfNeeded() }
            playerLeading.constant = target.secondaryLeading
            animateColumn { [weak self] in
                self?.isAnimatingColumn = false
                self?.view.setNeedsLayout()
            }
        } else {
            player.prepareForNewSize { [weak self] in self?.slideColumnAway() }
        }
    }

    private func slideColumnAway() {
        let width = view.bounds.width
        leaveSpread()
        playerLeading.constant = width
        setColumnInset(0)
        navigationWidth.constant = width
        animateColumn { [weak self] in
            guard let self else { return }
            self.isAnimatingColumn = false
            self.applyCompactLayout()
            self.returnSidebarIfSteppedBack()
            self.view.setNeedsLayout()
        }
    }

    /// A pane that goes while it is spread over the window (the person put the
    /// column away, or the queue ran out) leaves from beside the library, so
    /// the library comes back under it and the player ends as the mini player
    /// rather than a full-screen one.
    private func leaveSpread() {
        guard isPlayerFocused else { return }
        isPlayerFocused = false
        navigation.view.isHidden = false
        player.setFocused(false)
    }

    private func animateColumn(completion: @escaping () -> Void) {
        UIView.animate(
            withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            self.view.layoutIfNeeded()
        } completion: { _ in completion() }
    }

    /// Gives the player the whole window (artwork on one half, lyrics or the
    /// queue on the other, both ending at the fold) or hands the left half back
    /// to the library. Only meaningful while the window is split.
    func setPlayerFocused(_ focused: Bool) {
        guard isSplit, focused != isPlayerFocused else { return }
        player.prepareForNewSize { [weak self] in self?.givePlayerTheWindow(focused) }
    }

    private func givePlayerTheWindow(_ focused: Bool) {
        guard isSplit, focused != isPlayerFocused, let geometry = appliedGeometry else { return }
        isPlayerFocused = focused
        playerLeading.constant = focused ? 0 : geometry.secondaryLeading
        if !focused { navigation.view.isHidden = false }
        player.setFocused(focused)
        let finish = { [weak self] in
            guard let self else { return }
            self.navigation.view.isHidden = self.isPlayerFocused
        }
        guard !UIAccessibility.isReduceMotionEnabled, view.window != nil else {
            view.layoutIfNeeded()
            finish()
            return
        }
        UIView.animate(withDuration: 0.38, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0) {
            self.view.layoutIfNeeded()
        } completion: { _ in finish() }
    }

    func setHasCurrentTrack(_ hasTrack: Bool) {
        guard hasTrack != hasCurrentTrack else { return }
        hasCurrentTrack = hasTrack
        updateDockInset()
        refreshColumn(animated: true)
    }

    /// Keeps scroll content clear of the floating dock, wherever the player is
    /// drawn: the system's tab accessory reserves its own space, and the app's
    /// own dock takes the room it needs.
    private func updateDockInset() {
        navigation.dockClearance = (!isSplit && hasCurrentTrack) ? 68 : 0
    }

    private func applySplitLayout(_ geometry: AdaptiveLayout.SplitGeometry) {
        MidgarLog.debug(
            "Split layout: window \(view.bounds.size), division \(String(describing: view.divisionRegionFrame)), "
                + "primary \(geometry.primaryWidth), secondary at \(geometry.secondaryLeading)",
            category: .ui
        )
        isSplit = true
        appliedGeometry = geometry
        refreshVerticalBarConfiguration()
        if splitStyle == .column {
            navigationWidth.isActive = false
            navigationTrailing.isActive = true
            setColumnInset(view.bounds.width - geometry.secondaryLeading)
        } else {
            navigationTrailing.isActive = false
            navigationWidth.constant = geometry.primaryWidth
            navigationWidth.isActive = true
        }
        playerLeading.constant = isPlayerFocused ? 0 : geometry.secondaryLeading
        player.paneStyle = splitStyle
        dimmingView.isHidden = true
        updateDockInset()
        player.setPaneMode(true)
    }

    private func refreshVerticalBarConfiguration() {
        #if canImport(UIKit, _version: 9127.0.85)
        if #available(iOS 27.1, *) { setNeedsUpdateOfVerticalBarConfiguration() }
        #endif
    }

    private func applyCompactLayout() {
        isSplit = false
        refreshVerticalBarConfiguration()
        appliedGeometry = nil
        navigationWidth.isActive = false
        navigationTrailing.isActive = true
        setColumnInset(0)
        playerLeading.constant = 0
        let keepsExpanded = AdaptiveLayout.compactKeepsPlayerExpanded(wasSpread: isPlayerFocused, hasTrack: hasCurrentTrack)
        isPlayerFocused = false
        navigation.view.isHidden = false
        player.setFocused(false)
        dimmingView.isHidden = false
        updateDockInset()
        player.setPaneMode(false, keepsExpanded: keepsExpanded)
    }
}
