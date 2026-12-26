import AppKit
import Combine
import MidgarCore
import MidgarOffers
import MidgarOffersUI
import FlaccyCore
import FlaccyEngine

/// The first thing the Mac shows: where you left off, what to go back to, what
/// was made for you and what is new, put together from a `HomeFeed` that is
/// built off the main actor and rebuilt when anything it reads changes.
final class MacHomeViewController: NSViewController {

    static let sidePadding: CGFloat = 32
    static let maximumContentWidth: CGFloat = 1500
    static let wideBreakpoint: CGFloat = 1100

    private let backdrop = MacHomeBackdropView()
    private let launchPlaceholder = MacHomeLaunchPlaceholderView()
    private let scrollView = NSScrollView()
    private let document = MacPageDocumentView()
    private let column = NSStackView()
    private var emptyHost: NSView?
    private var backdropTop: NSLayoutConstraint?
    private var columnFill: NSLayoutConstraint?
    private var topRows: [MacHomeTopRow] = []
    private var heroRow: MacHomeTopRow?
    private var strips: [MacHomeStrip] = []
    private var observers: [NSObjectProtocol] = []
    private var surfaceCancellable: AnyCancellable?
    private var feed: HomeFeed?
    private var generation = 0
    private var refreshPending = false
    private lazy var launchGate = HomeLaunchGate { [weak self] in self?.scheduleRefresh() }
    private var isVisible = false
    private var hasRevealed = false
    private var leadLog = HomeLeadLog()
    private let historyPrefetch = HomeHistoryPrefetch()
    private(set) lazy var todaysAlbum = MacHomeTodaysAlbum(host: self)

    override func loadView() {
        historyPrefetch.start()
        HomeFirstScreen.preloadRemembered()
        let root = AppearanceObservingView()
        root.wantsLayer = true
        view = root

        backdrop.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(backdrop)

        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 32
        column.translatesAutoresizingMaskIntoConstraints = false
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(column)

        scrollView.documentView = document
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.automaticallyAdjustsContentInsets = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)

        let backdropTop = backdrop.topAnchor.constraint(equalTo: root.topAnchor)
        self.backdropTop = backdropTop
        let fill = column.widthAnchor.constraint(equalTo: document.widthAnchor, constant: -Self.sidePadding * 2)
        fill.priority = NSLayoutConstraint.Priority(750)
        columnFill = fill

        NSLayoutConstraint.activate([
            backdropTop,
            backdrop.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            backdrop.heightAnchor.constraint(equalToConstant: MacHomeBackdropView.height),

            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            document.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),

            column.topAnchor.constraint(equalTo: document.topAnchor, constant: 20),
            column.centerXAnchor.constraint(equalTo: document.centerXAnchor),
            column.widthAnchor.constraint(lessThanOrEqualToConstant: Self.maximumContentWidth),
            column.leadingAnchor.constraint(greaterThanOrEqualTo: document.leadingAnchor, constant: Self.sidePadding),
            column.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -24),
            fill,
        ])

        document.onWidthChange = { [weak self] width in self?.widthDidChange(width) }
        scrollView.contentView.postsBoundsChangedNotifications = true
        setupLaunchPlaceholder(in: root)
    }

    /// Holds the page back until its first real frame, with the placeholder
    /// standing where the hero and the first shelf will be.
    private func setupLaunchPlaceholder(in root: NSView) {
        scrollView.alphaValue = 0
        launchPlaceholder.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(launchPlaceholder)
        let fill = launchPlaceholder.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -Self.sidePadding * 2)
        fill.priority = NSLayoutConstraint.Priority(750)
        NSLayoutConstraint.activate([
            launchPlaceholder.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 20),
            launchPlaceholder.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            launchPlaceholder.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            launchPlaceholder.widthAnchor.constraint(lessThanOrEqualToConstant: Self.maximumContentWidth),
            launchPlaceholder.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: Self.sidePadding),
            fill,
        ])
        launchPlaceholder.appear()
    }

    /// The page fades up over the placeholder, its covers already loaded,
    /// while the placeholder fades out.
    private func revealFirstFrame() {
        hasRevealed = true
        launchPlaceholder.dismiss()
        let page: [NSView] = [scrollView] + (emptyHost.map { [$0] } ?? [])
        guard view.window != nil else {
            scrollView.alphaValue = 1
            return
        }
        emptyHost?.alphaValue = 0
        scrollView.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.4
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            page.forEach { $0.animator().alphaValue = 1 }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        MidgarOfferRibbon.attach(to: self) { [weak self] in
            self?.welcomesRibbon ?? false
        } openPlans: { _ in
            (NSApp.delegate as? MacAppDelegate)?.presentPaywall(placement: .ribbon)
        }
    }

    /// Never over the first launch's showpiece or a card of Home's own that already names the plan and its price, nor before
    /// the free days have started.
    private var welcomesRibbon: Bool {
        guard MidgarOffers.isRehearsing || !Self.isStaged else { return false }
        return PurchaseManager.shared.welcomesOffers && hasRevealed && MacLibrarySurfaceModel.shared.state.value.surface != .debut
            && (feed?.promo?.placement ?? .pageEnd) == .pageEnd
    }

    /// A launch that drives itself for a picture or an exercise.
    private static var isStaged: Bool {
        #if DEBUG
        CommandLine.arguments.contains { argument in
            ["--shot", "--exercise", "--seed", "--capture", "--memory"].contains { argument.hasPrefix($0) }
        }
        #else
        false
        #endif
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        isVisible = true
        startObserving()
        scheduleRefresh()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        isVisible = false
        stopObserving()
        todaysAlbum.leave()
    }

    isolated deinit {
        stopObserving()
    }

    func presentCustomize() {
        guard presentedViewControllers?.isEmpty ?? true else { return }
        presentAsSheet(MacHomeCustomizeViewController())
    }

    #if DEBUG
    /// Moves the page so the album of the day stands in its middle, for a capture.
    func demoShowTodaysAlbum() {
        view.layoutSubtreeIfNeeded()
        guard let section = todaysAlbum.shown?.superview else { return }
        let frame = section.convert(section.bounds, to: document)
        scrollForCapture(to: max(frame.midY - scrollView.contentView.bounds.height / 2, 0))
    }

    func scrollForCapture(to offset: CGFloat) {
        view.layoutSubtreeIfNeeded()
        let clip = scrollView.contentView
        let end = document.frame.height + clip.contentInsets.bottom - clip.bounds.height
        clip.scroll(to: NSPoint(x: 0, y: min(offset - clip.contentInsets.top, end)))
        scrollView.reflectScrolledClipView(clip)
    }
    #endif

    private var contentWidth: CGFloat {
        min(max(document.bounds.width - Self.sidePadding * 2, 0), Self.maximumContentWidth)
    }

    private var isWide: Bool {
        contentWidth >= Self.wideBreakpoint
    }

    private func widthDidChange(_ width: CGFloat) {
        topRows.forEach { $0.fit(in: contentWidth, wide: isWide) }
        strips.forEach { $0.fit(in: contentWidth) }
        todaysAlbum.fit(contentWidth)
    }

    private func startObserving() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            AudioPlayer.trackDidChange,
            AudioPlayer.playbackStateDidChange,
            AudioPlayer.queueDidChange,
            RecentContextStore.didChange,
            HomeLayoutStore.didChange,
            PurchaseManager.stateDidChange,
            DiscoverStore.leafDidChange,
            WantlistService.didChange,
            .NSCalendarDayChanged,
            NSApplication.didBecomeActiveNotification,
            OnboardingPanelView.didDismiss,
        ] + HomeLaunchGate.openingNotifications
        for name in names {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleRefresh() }
            })
        }
        observers.append(center.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scrollDidMove() }
        })
        surfaceCancellable = MacLibrarySurfaceModel.shared.state
            .map { $0.surface == .debut }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in self?.scheduleRefresh() }
    }

    private func stopObserving() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        surfaceCancellable = nil
    }

    private func scrollDidMove() {
        let clip = scrollView.contentView
        let offset = clip.bounds.origin.y + clip.contentInsets.top
        backdropTop?.constant = -max(offset, 0)
    }

    private func scheduleRefresh() {
        guard isVisible, !refreshPending else { return }
        refreshPending = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            self?.refreshPending = false
            self?.refresh()
        }
    }

    /// Reads what Home needs on the main actor, builds the feed off it, and
    /// keeps the answer only if nothing newer has been asked for since.
    /// Until the first frame is up it waits for what a launch puts back
    /// (`HomeLaunchGate`), and keeps the build that started first even when a
    /// newer one overtakes it, then loads the covers that frame shows before
    /// revealing it.
    private func refresh() {
        guard isVisible, hasRevealed || !launchGate.isHolding else { return }
        generation += 1
        let token = generation
        let inputs = HomeFeedInputs.current()
        let isFirstFrame = !hasRevealed
        let launchHistory = isFirstFrame ? historyPrefetch.claim() : nil
        let began = DispatchTime.now().uptimeNanoseconds
        Task.detached(priority: .userInitiated) { [weak self] in
            var clock = HomeBuildClock()
            if isFirstFrame { SpellingMemo.warm(for: inputs.tracks) }
            clock.lap("spelling")
            let prefetched = await HomeHistoryPrefetch.rows(launchHistory, at: inputs.now)
            clock.lap("wait")
            let built = HomeFeedBuilder.build(inputs, history: prefetched, clock: &clock)
            let firstScreen = HomeFirstScreen.albums(in: built, mixCovers: [:])
            HomeFirstScreen.remember(firstScreen)
            if isFirstFrame {
                let missing = HomeFirstScreen.missingCovers(firstScreen)
                await HomeFirstScreen.prewarmCovers(firstScreen)
                clock.lap("covers \(missing)/\(firstScreen.count)")
            }
            let stages = clock.summary
            await MainActor.run {
                guard let self, self.generation == token || !self.hasRevealed else { return }
                if !self.hasRevealed {
                    let milliseconds = (DispatchTime.now().uptimeNanoseconds - began) / 1_000_000
                    MidgarLog.info("Home first frame built in \(milliseconds) ms (\(stages))", category: .performance)
                }
                self.apply(built)
            }
        }
    }

    private func apply(_ feed: HomeFeed) {
        self.feed = feed
        #if !LEGACY_MAC_HANDOFF
        WidgetShelfPublisher.shared.adopt(jumpBackIn: feed.jumpBackIn.map { ($0.context, $0.coverAlbums) })
        #endif
        leadLog.note(feed)
        let clip = scrollView.contentView
        let restore = clip.bounds.origin.y
        clearColumn()
        emptyHost?.removeFromSuperview()
        emptyHost = nil
        HomePromoOffers.loadIfNeeded(for: feed.promo)
        scrollView.isHidden = feed.hero == .empty
        backdrop.show(heroCover(of: feed))
        guard feed.hero != .empty else {
            showFirstRun(feed)
            if !hasRevealed { revealFirstFrame() }
            return
        }

        let index = MacHomeCoverIndex(albums: Library.shared.albums)
        var position = 0
        let blocks = feed.blocks
        while position < blocks.count {
            let block = blocks[position]
            if case .single(.resume) = block, position + 1 < blocks.count, case .single(.jumpBackIn) = blocks[position + 1],
               !feed.jumpBackIn.isEmpty {
                addTopRow(hero: true, panel: true, feed: feed)
                position += 2
                continue
            }
            add(block, feed: feed, index: index)
            position += 1
        }
        addPromoBesideThePage(feed)
        document.layoutSubtreeIfNeeded()
        widthDidChange(document.bounds.width)
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: restore))
        scrollView.reflectScrolledClipView(clip)
        if !hasRevealed { revealFirstFrame() }
    }

    private func clearColumn() {
        for view in column.arrangedSubviews {
            column.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        topRows = []
        heroRow = nil
        strips = []
    }

    /// With nothing of the person's own in the library the page is the card
    /// that brings music in, alone and centred. It stays away while the panel
    /// asks the same, or shows the music already on its way in.
    private func showFirstRun(_ feed: HomeFeed) {
        guard OnboardingPanelView.visibility == .hide, let card = promoView(feed) else { return }
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -Self.sidePadding * 2),
        ])
        emptyHost = card
    }

    /// The footnote and the last-day card go straight under the hero, the
    /// value card ends the page, and a card that replaces the hero was already
    /// placed where the hero stands, unless Continue is turned off and there
    /// is no hero row to stand in for: then it leads the page.
    private func addPromoBesideThePage(_ feed: HomeFeed) {
        guard let promo = feed.promo else { return }
        if promo.placement == .replacesHero, heroRow != nil { return }
        guard let extra = promoView(feed) else { return }
        extra.translatesAutoresizingMaskIntoConstraints = false
        switch promo.placement {
        case .replacesHero:
            column.insertArrangedSubview(extra, at: 0)
        case .heroFootnote, .belowHero:
            let index = heroRow.flatMap { column.arrangedSubviews.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
            column.insertArrangedSubview(extra, at: index)
            if let heroRow, promo.placement == .heroFootnote { column.setCustomSpacing(12, after: heroRow) }
        case .pageEnd:
            column.addArrangedSubview(extra)
        }
        let limit = extra is MacHomePromoNote
            ? extra.widthAnchor.constraint(equalTo: column.widthAnchor)
            : extra.widthAnchor.constraint(lessThanOrEqualTo: column.widthAnchor)
        limit.isActive = true
    }

    private func add(_ block: HomeBlock, feed: HomeFeed, index: MacHomeCoverIndex) {
        switch block {
        case .single(.resume):
            addTopRow(hero: true, panel: false, feed: feed)
        case .single(.jumpBackIn):
            addTopRow(hero: false, panel: !feed.jumpBackIn.isEmpty, feed: feed)
        case .single(.madeForYou):
            addFull(madeForYou(feed, index: index))
        case .single(.recentlyAdded):
            addFull(recentlyAdded(feed))
        case .single(.todaysAlbum):
            addFull(todaysAlbumSection(feed))
        case .single(let section):
            addStrip([section], feed: feed)
        case .pair(let first, let second):
            addStrip([first, second], feed: feed)
        }
    }

    private func addStrip(_ sections: [HomeSection], feed: HomeFeed) {
        let cards = sections.compactMap { card(for: $0, feed: feed) }
        guard !cards.isEmpty else { return }
        let strip = MacHomeStrip(cards)
        strip.fit(in: contentWidth)
        strips.append(strip)
        addFull(strip)
    }

    private func card(for section: HomeSection, feed: HomeFeed) -> MacHomeStripCard? {
        switch section {
        case .onThisDay: memoryCard(feed)
        case .thisWeek: weekCard(feed)
        default: nil
        }
    }

    private func addFull(_ view: NSView) {
        column.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
    }

    private func addTopRow(hero: Bool, panel: Bool, feed: HomeFeed) {
        let row = MacHomeTopRow()
        if hero { row.setHero(heroView(feed)) }
        if panel { row.setPanel(jumpBackInPanel(feed)) }
        row.fit(in: contentWidth, wide: isWide)
        topRows.append(row)
        if hero { heroRow = row }
        addFull(row)
    }

    private func heroCover(of feed: HomeFeed) -> Album? {
        if feed.promo?.placement == .replacesHero { return nil }
        switch feed.hero {
        case .resume: return feed.resume?.album
        case .upNext: return feed.upNext?.albums.first
        case .dayOne: return feed.dayOne?.coverAlbums.first
        case .empty: return nil
        }
    }
}

/// Library albums by their identity, so a mix's tracks can be turned into the
/// albums for its cover without scanning the library once per track.
struct MacHomeCoverIndex {

    private let index: HomeFeedBuilder.AlbumIndex

    init(albums: [Album]) {
        index = HomeFeedBuilder.AlbumIndex(albums: albums)
    }

    func albums(for tracks: [Track]) -> [Album] {
        HomeFeedBuilder.coverAlbums(tracks, index: index)
    }

    func album(titled title: String, credit: String) -> Album? {
        index.album(title: title, artist: credit)
    }
}
