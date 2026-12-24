import AppKit
import MidgarCore
import Combine
import FlaccyCore

/// Hosts the selected section's view controller in the split view's content
/// column. Library sections are drill-down stacks that keep their state while
/// the user switches around; reveal notifications jump to an album or artist
/// detail from anywhere; the first-launch onboarding panel floats on top
/// until the library has music, and grows into the Debut while one is being
/// built for the first time.
final class ContentRouter: NSViewController {

    private(set) var currentSection: SidebarSection?
    private var currentChild: NSViewController?
    private var sectionControllers: [SidebarSection: NSViewController] = [:]
    private var onboardingView: OnboardingPanelView?
    private let backdrop = AmbientBackdropView(vivid: true)
    private let column = MacColumnHostView()
    private var surfaceCancellable: AnyCancellable?

    /// How far the library dims behind the Debut panel, so the grid the reader
    /// is about to land in stays visible underneath instead of being replaced by
    /// a second empty state.
    private static let debutContentAlpha: CGFloat = 0.55
    private static let panelFade: TimeInterval = 0.45

    /// Where the pages go: inside the column's own content, so none of them moves the sidebar. The first page is shown
    /// before the window asks for the column, and without the view loaded first the backdrop would come in over that page.
    private var pages: NSView {
        loadViewIfNeeded()
        return column.content
    }

    override func loadView() {
        view = column
        view.wantsLayer = true
        fill(with: backdrop)
        backdrop.apply(NowPlayingPaletteService.shared.current, animated: false)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        NowPlayingPaletteService.shared.start()
        NotificationCenter.default.addObserver(
            self, selector: #selector(nowPlayingPaletteChanged), name: .flaccyNowPlayingPaletteChanged, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleRevealAlbum(_:)), name: .flaccyRevealAlbum, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleRevealArtist(_:)), name: .flaccyRevealArtist, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleRevealGenre(_:)), name: .flaccyRevealGenre, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleRevealPlaylist(_:)), name: .flaccyRevealPlaylist, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleOpenRecapWeek), name: .flaccyOpenRecapWeek, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleCustomizeHome), name: .flaccyCustomizeHome, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshOnboarding), name: Library.didUpdateNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshOnboarding), name: OnboardingPanelView.didDismiss, object: nil
        )
        surfaceCancellable = MacLibrarySurfaceModel.shared.state
            .removeDuplicates()
            .sink { [weak self] state in
                self?.render(state)
            }
        render(MacLibrarySurfaceModel.shared.state.value)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func show(_ section: SidebarSection) {
        guard section != currentSection else { return }
        currentSection = section

        let next = controller(for: section)
        if let currentChild {
            currentChild.view.removeFromSuperview()
            currentChild.removeFromParent()
        }
        addChild(next)
        next.view.alphaValue = onboardingView?.isPresentingDebut == true ? Self.debutContentAlpha : 1
        fill(with: next.view, below: onboardingView)
        currentChild = next
        ActiveSection.current = section
        NotificationCenter.default.post(name: .flaccySectionDidChange, object: nil)
        keepOnboardingInFront()
        MidgarLog.info("Content router showing \(section.title)", category: .ui)
    }

    /// Puts a view over the whole column, in front of what is there or right behind `front`.
    private func fill(with subview: NSView, below front: NSView? = nil) {
        subview.translatesAutoresizingMaskIntoConstraints = false
        pages.addSubview(subview, positioned: front == nil ? .above : .below, relativeTo: front)
        NSLayoutConstraint.activate([
            subview.topAnchor.constraint(equalTo: pages.topAnchor),
            subview.leadingAnchor.constraint(equalTo: pages.leadingAnchor),
            subview.trailingAnchor.constraint(equalTo: pages.trailingAnchor),
            subview.bottomAnchor.constraint(equalTo: pages.bottomAnchor),
        ])
    }

    func revealAlbum(title: String, artist: String, trackPath: String? = nil) {
        guard let album = AlbumLookup.album(titled: title, by: [artist], in: Library.shared.albums) else {
            MacToast.show(String(localized: "\u{201C}\(title)\u{201D} is no longer in your library."), style: .info, in: view.window)
            return
        }
        switchTo(.albums)
        guard let stack = sectionControllers[.albums] as? ContentStackController else { return }
        stack.popToRoot()
        let detail = makeAlbumDetail(album, in: stack)
        stack.push(detail)
        guard let trackPath else { return }
        detail.reveal(trackPath: trackPath)
    }

    func revealArtist(_ name: String, mbid: String? = nil) {
        switchTo(.artists)
        guard let stack = sectionControllers[.artists] as? ContentStackController else { return }
        stack.popToRoot()
        stack.push(makeArtistDetail(name, mbid: mbid, in: stack))
    }

    func revealGenre(key: String) {
        switchTo(.genres)
        guard let stack = sectionControllers[.genres] as? ContentStackController else { return }
        stack.popToRoot()
        stack.push(makeGenreDetail(key, in: stack))
    }

    @objc private func handleRevealGenre(_ notification: Notification) {
        guard let key = notification.userInfo?[LibraryNavigator.Key.genre] as? String else { return }
        revealGenre(key: key)
    }

    func revealPlaylist(id: Int64) {
        guard let record = (try? DatabaseManager.shared.fetchAllPlaylists())?.first(where: { $0.id == id }) else {
            MacToast.show(String(localized: "That playlist is no longer in your library."), style: .info, in: view.window)
            return
        }
        switchTo(.playlists)
        guard let stack = sectionControllers[.playlists] as? ContentStackController else { return }
        stack.popToRoot()
        stack.push(PlaylistDetailViewController(playlist: record))
    }

    @objc private func handleRevealPlaylist(_ notification: Notification) {
        guard let id = notification.userInfo?["playlistID"] as? Int64 else { return }
        revealPlaylist(id: id)
    }

    @objc private func handleOpenRecapWeek() {
        switchTo(.charts)
        (sectionControllers[.charts] as? ChartsViewController)?.show(period: .week)
    }

    @objc private func handleCustomizeHome() {
        switchTo(.home)
        (sectionControllers[.home] as? MacHomeViewController)?.presentCustomize()
    }

    @objc private func handleRevealAlbum(_ notification: Notification) {
        guard let title = notification.userInfo?[LibraryNavigator.Key.albumTitle] as? String,
              let artist = notification.userInfo?[LibraryNavigator.Key.artist] as? String else { return }
        revealAlbum(title: title, artist: artist, trackPath: notification.userInfo?[LibraryNavigator.Key.trackPath] as? String)
    }

    @objc private func handleRevealArtist(_ notification: Notification) {
        guard let name = notification.userInfo?[LibraryNavigator.Key.artist] as? String else { return }
        revealArtist(name, mbid: notification.userInfo?[LibraryNavigator.Key.mbid] as? String)
    }

    /// Always posts the section notification — even when the target section is
    /// already current — because MainSplitViewController relies on it to close
    /// the Now Playing overlay before the reveal is pushed underneath it.
    private func switchTo(_ section: SidebarSection) {
        NotificationCenter.default.post(
            name: .flaccyShowSection,
            object: nil,
            userInfo: [SectionNotificationKey.section: section.rawValue]
        )
        show(section)
    }

    private func controller(for section: SidebarSection) -> NSViewController {
        if let existing = sectionControllers[section] { return existing }
        let created = makeController(for: section)
        sectionControllers[section] = created
        return created
    }

    private func makeController(for section: SidebarSection) -> NSViewController {
        switch section {
        case .home:
            return MacHomeViewController()
        case .discover:
            return makeDiscover()
        case .albums:
            let grid = AlbumGridViewController()
            let stack = ContentStackController(root: grid)
            grid.onOpenAlbum = { [weak self, weak stack] album in
                guard let self, let stack else { return }
                stack.push(self.makeAlbumDetail(album, in: stack))
            }
            return stack
        case .songs:
            return SongsTableViewController()
        case .artists:
            let artists = ArtistsViewController()
            let stack = ContentStackController(root: artists)
            artists.onOpenArtist = { [weak self, weak stack] name in
                guard let self, let stack else { return }
                stack.push(self.makeArtistDetail(name, in: stack))
            }
            return stack
        case .genres:
            let genres = GenresViewController()
            let stack = ContentStackController(root: genres)
            genres.onOpenGenre = { [weak self, weak stack] key in
                guard let self, let stack else { return }
                stack.push(self.makeGenreDetail(key, in: stack))
            }
            return stack
        case .playlists:
            let playlists = PlaylistsViewController()
            let stack = ContentStackController(root: playlists)
            playlists.onOpenPlaylist = { [weak stack] record in
                stack?.push(PlaylistDetailViewController(playlist: record))
            }
            playlists.onOpenSmartPlaylist = { [weak stack] record in
                guard let stack, let id = record.id else { return }
                let page = MacSmartPlaylistViewController(playlistID: id, name: record.name)
                page.onVanish = { [weak stack, weak page] in
                    guard let stack, let page, stack.topViewController === page else { return }
                    stack.pop()
                }
                stack.push(page)
            }
            return stack
        case .wantlist:
            return WantlistViewController()
        case .charts:
            return ChartsViewController()
        case .yearInMusic:
            return YearInMusicViewController()
        case .listeningGuide:
            return ListeningGuideViewController()
        }
    }

    /// Discover, whose pages open the library's own pages of an artist and an album on the same stack.
    private func makeDiscover() -> ContentStackController {
        weak var stack: ContentStackController?
        let pages = MacDiscoverPages(
            artist: { [weak self] name, id in stack.flatMap { stack in self?.makeArtistDetail(name, mbid: id, in: stack) } },
            album: { [weak self] album in stack.flatMap { stack in self?.makeAlbumDetail(album, in: stack) } }
        )
        let made = ContentStackController(root: MacDiscoverViewController(pages: pages))
        stack = made
        return made
    }

    private func makeAlbumDetail(_ album: Album, in stack: ContentStackController) -> AlbumDetailViewController {
        let detail = AlbumDetailViewController(album: album)
        detail.onSelectArtist = { [weak self] name in
            self?.revealArtist(name)
        }
        return detail
    }

    private func makeGenreDetail(_ key: String, in stack: ContentStackController) -> MacGenreDetailViewController {
        let detail = MacGenreDetailViewController(genreKey: key)
        detail.onOpenAlbum = { [weak self, weak stack] album in
            guard let self, let stack else { return }
            stack.push(self.makeAlbumDetail(album, in: stack))
        }
        detail.onVanish = { [weak stack, weak detail] in
            guard let stack, let detail, stack.topViewController === detail else { return }
            stack.pop()
        }
        return detail
    }

    private func makeArtistDetail(_ name: String, mbid: String? = nil, in stack: ContentStackController) -> ArtistDetailViewController {
        let detail = ArtistDetailViewController(artist: name, mbid: mbid)
        detail.onOpenAlbum = { [weak self, weak stack] album in
            guard let self, let stack else { return }
            stack.push(self.makeAlbumDetail(album, in: stack))
        }
        detail.onSelectArtist = { [weak self, weak stack] other in
            guard let self, let stack else { return }
            stack.push(self.makeArtistDetail(other, in: stack))
        }
        detail.onSelectArtistWithID = { [weak self, weak stack] other, mbid in
            guard let self, let stack else { return }
            stack.push(self.makeArtistDetail(other, mbid: mbid, in: stack))
        }
        return detail
    }

    @objc private func nowPlayingPaletteChanged() {
        backdrop.apply(NowPlayingPaletteService.shared.current, animated: true)
    }

    private func render(_ state: MacLibrarySurfaceModel.State) {
        refreshOnboarding()
        onboardingView?.render(state)
    }

    /// Brings the panel up or lets it go. A folder that was just chosen is no reason to: the load it starts says what the
    /// panel is to become.
    @objc private func refreshOnboarding() {
        let visibility = OnboardingPanelView.visibility
        if visibility == .show, onboardingView == nil {
            installOnboardingPanel()
        } else if visibility == .hide, onboardingView != nil {
            dismissOnboardingPanel()
            MidgarLog.info("Onboarding panel dismissed", category: .ui)
        }
    }

    /// Puts the panel up in the shape it is needed in, fading in over a window already in use: a first build that starts
    /// after the welcome was closed gets its Debut and not the welcome again.
    private func installOnboardingPanel() {
        let panel = OnboardingPanelView()
        panel.render(MacLibrarySurfaceModel.shared.state.value)
        fill(with: panel)
        onboardingView = panel
        keepOnboardingInFront()
        if view.window?.isVisible == true {
            panel.alphaValue = 0
            fade { panel.animator().alphaValue = 1 }
        }
        MidgarLog.info("Onboarding panel shown", category: .ui)
    }

    /// The panel falls away while the page it was standing in front of comes up to full strength, so the library the
    /// reader watched being built is literally the one they land in.
    private func dismissOnboardingPanel() {
        guard let panel = onboardingView else { return }
        onboardingView = nil
        panel.isLeaving = true
        fade { [currentChild] in
            panel.animator().alphaValue = 0
            currentChild?.view.animator().alphaValue = 1
        } then: {
            panel.removeFromSuperview()
        }
    }

    private func fade(_ animations: @escaping () -> Void, then completion: @escaping @MainActor () -> Void = {}) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : Self.panelFade
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animations()
        } completionHandler: {
            MainActor.assumeIsolated { completion() }
        }
    }

    /// The welcome panel has to stay in front of whichever section is showing.
    /// Loading a section's view can install the panel in the middle of `show`,
    /// before AppKit has inserted that view, which left the panel behind an
    /// empty grid that took every click: neither of its buttons answered.
    private func keepOnboardingInFront() {
        guard let onboardingView, pages.subviews.last !== onboardingView else { return }
        pages.addSubview(onboardingView, positioned: .above, relativeTo: nil)
    }

}

/// The Mac's single reader of `LibrarySurfaceRouter`.
///
/// Three surfaces ask the same question — the status strip, the titlebar chip
/// and the onboarding panel — so the two streams they depend on are merged once,
/// here, and routed once. Merging matters: the load snapshot and its fraction
/// arrive on one notification and the job on another, and a surface that
/// subscribed to both separately could apply them in either order.
@MainActor
final class MacLibrarySurfaceModel {

    static let shared = MacLibrarySurfaceModel()

    struct State: Equatable {
        var surface: LibrarySurface = .none
        var load: LibraryLoadProgress = .idle
        var fraction: Double = 0
        var job: EnrichmentJobProgress = .idle
        var act: LibraryDebutAct = .indexing
    }

    /// How often the Debut re-asks the director while the second act is running,
    /// so the 90 s curtain fires even when a stalled job has stopped publishing.
    private static let curtainTick: TimeInterval = 0.5

    /// How long a first build may run before it takes the panel. An empty
    /// folder, which is what a new Mac starts with, and a handful of songs are
    /// read in less, and a panel that grew for them would shrink again at once.
    private static let debutGrace: Duration = .milliseconds(300)

    let state = CurrentValueSubject<State, Never>(State())

    private var router = LibrarySurfaceRouter()
    private var director = LibraryDebutDirector()
    private var cancellables: Set<AnyCancellable> = []
    private var curtainTimer: Timer?
    private var finishingSince: Date?
    private var firstBuildBegan: ContinuousClock.Instant?
    private var conclusion: Task<Void, Never>?
    private var started = false

    /// Read once, at launch, and never re-read. The router's debut latch is
    /// released by `releaseDebut()` alone; letting this flip to true mid-Debut —
    /// which it would, the moment the first build is written — would drop the
    /// showpiece halfway through.
    private var debutCompleted = false

    /// Hears the coordinator's notifications alone: the seed below reads its
    /// still idle box, which is not the job saying anything.
    private var jobWatch = LibraryDebutJobWatch()

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        debutCompleted = Self.readDebutCompleted()

        NotificationCenter.default.publisher(for: Library.progressDidChange)
            .compactMap(Self.loadProgress(from:))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] progress, fraction in
                self?.apply { $0.load = progress; $0.fraction = fraction }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: EnrichmentCoordinator.progressDidChange)
            .compactMap(Self.jobProgress(from:))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] job in
                self?.jobWatch.jobReported()
                self?.apply { $0.job = job }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: Library.didUpdateNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.apply { _ in }
            }
            .store(in: &cancellables)

        apply { $0.job = EnrichmentCoordinator.shared.progress }
    }

    /// Reads a load-progress notification on the thread that posted it, which is why this is not isolated.
    private nonisolated static func loadProgress(from notification: Notification) -> (LibraryLoadProgress, Double)? {
        guard let progress = notification.userInfo?[Library.ProgressKey.progress] as? LibraryLoadProgress,
              let fraction = notification.userInfo?[Library.ProgressKey.fraction] as? Double
        else { return nil }
        return (progress, fraction)
    }

    /// Reads an enrichment-progress notification on the thread that posted it, which is why this is not isolated.
    private nonisolated static func jobProgress(from notification: Notification) -> EnrichmentJobProgress? {
        notification.userInfo?[EnrichmentCoordinator.ProgressKey.progress] as? EnrichmentJobProgress
    }

    /// Records the finished Debut and lets the router out of its latch.
    private func completeDebut(_ summary: LibraryDebutSummary) {
        debutCompleted = true
        router.releaseDebut()
        guard Library.shared.holdsOwnMusic else {
            MidgarLog.info("Debut over the sample album only; the person's own music keeps its Debut", category: .ui)
            apply { _ in }
            return
        }
        LibraryStartupProbe.markIndexed()
        do {
            try DatabaseManager.shared.saveLibraryDebut(summary)
        } catch {
            MidgarLog.error("Saving library debut failed: \(error.localizedDescription)", category: .database)
        }
        apply { _ in }
    }

    private func apply(_ mutate: (inout State) -> Void) {
        var next = state.value
        mutate(&next)

        let albums = Library.shared.albums.count
        next.surface = router.route(
            load: next.load,
            job: next.job,
            debutCompleted: debutCompleted,
            hasLibrary: albums > 0,
            elapsed: jobElapsed(next.job)
        )

        if router.debutIsPending, advanceDebut(next, albumCount: albums) == .done {
            next.surface = .none
        }
        next.surface = heldForItsGrace(next.surface)
        next.act = director.act
        state.value = next
        updateCurtainTimer(for: next)
        if next.act == .summary { concludeDebut() }
    }

    /// Holds a Debut back until its build has outlasted the grace, and looks
    /// again then, because a load may have nothing more to say about itself.
    private func heldForItsGrace(_ surface: LibrarySurface) -> LibrarySurface {
        guard surface == .debut else {
            firstBuildBegan = nil
            return surface
        }
        guard let firstBuildBegan else {
            self.firstBuildBegan = .now
            Task { [weak self] in
                try? await Task.sleep(for: Self.debutGrace)
                self?.apply { _ in }
            }
            return .none
        }
        return firstBuildBegan.duration(to: .now) < Self.debutGrace ? .none : .debut
    }

    /// Ends the Debut once the lookups that follow the scan have settled: its
    /// figures are kept for Settings, and nothing comes up over music in use.
    private func concludeDebut() {
        guard router.debutIsPending, conclusion == nil else { return }
        conclusion = Task { [weak self] in
            let summary = await Library.shared.debutSummary()
            self?.conclusion = nil
            self?.completeDebut(summary)
        }
    }

    /// Advances the Debut and reports the act it landed on. A first build that
    /// produced no albums has nothing to show off: the director reports `.done`
    /// straight away and the latch is released here without writing
    /// `libraryDebut`, because an empty folder is not a library that was built.
    private func advanceDebut(_ state: State, albumCount: Int) -> LibraryDebutAct {
        director.advance(
            load: state.load, job: state.job, albumCount: albumCount,
            elapsedInFinishing: elapsedInFinishing(director.act),
            jobHeardFrom: jobWatch.isWordFinal(
                isReadingDisk: director.act == .indexing || Library.shared.isReadingCovers || Library.shared.isReceivingSongs,
                now: Date()
            )
        )
        if director.act == .done { router.releaseDebut() }
        return director.act
    }

    private func jobElapsed(_ job: EnrichmentJobProgress) -> TimeInterval {
        guard let startedAt = job.startedAt else { return 0 }
        return Date().timeIntervalSince(startedAt)
    }

    private func elapsedInFinishing(_ act: LibraryDebutAct) -> TimeInterval {
        guard act == .finishing else {
            finishingSince = nil
            return 0
        }
        guard let finishingSince else {
            self.finishingSince = Date()
            return 0
        }
        return Date().timeIntervalSince(finishingSince)
    }

    private func updateCurtainTimer(for state: State) {
        let wanted = router.debutIsPending && state.act == .finishing
        guard wanted else {
            curtainTimer?.invalidate()
            curtainTimer = nil
            return
        }
        guard curtainTimer == nil else { return }
        curtainTimer = Timer.scheduledTimer(withTimeInterval: Self.curtainTick, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply { _ in } }
        }
    }

    private static func readDebutCompleted() -> Bool {
        if LibraryStartupProbe.hadIndexedLibrary { return true }
        return ((try? DatabaseManager.shared.libraryDebut()) ?? nil) != nil
    }
}
