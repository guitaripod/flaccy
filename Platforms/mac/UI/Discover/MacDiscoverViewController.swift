import AppKit
import FlaccyCore

/// Discover on the Mac: the music a person does not have yet. Today's album with a ranking and a calendar beside it where
/// the window has room, and the shelves under them over its whole width, two to a line on a big display. Words typed in the
/// toolbar put what they find in the page's place.
final class MacDiscoverViewController: NSViewController {

    private static let everything = "all"
    private static let bar: (top: CGFloat, height: CGFloat, gap: CGFloat) = (10, 28, 8)

    private let model = DiscoverPageModel()
    private let pages: MacDiscoverPages
    private lazy var actions = MacDiscoverActions(host: self, pages: pages)
    private lazy var results = MacDiscoverSearchView(MacDiscoverActions(host: self, pages: pages))
    private let backdrop = MacHomeBackdropView()
    private let clear = MacDiscoverClearToolbarView()
    private let chips = FilterChipsBar()
    private let browse = MacHomeLinkButton(title: DiscoverCopy.browseAll, symbol: "square.grid.2x2", color: .labelColor)
    private let scroll = NSScrollView()
    private let document = FlippedView()
    private let stage = MacDiscoverStageView()
    private let waiting = MacDiscoverWaitingView()
    private let notice = MacDiscoverNoticeView()
    private let prompt = MacDiscoverPromptView()
    private let foot = GlassCapsuleButton(title: DiscoverCopy.browseAll, symbolName: "square.grid.2x2")
    private let sources = MacDiscoverSourcesView.make()
    private let trouble = MacDiscoverTroubleView()
    private var skeleton: MacDiscoverSkeletonView?
    private var shelves: [Discover.ShelfKind: MacDiscoverShelfView] = [:]
    private var lines: [[DiscoverPageModel.Block]] = []
    private var front: Discover.Front?
    private var room = CGSize.zero
    private var families: [Discover.Family]?
    private var observers: [NSObjectProtocol] = []

    init(pages: MacDiscoverPages) {
        self.pages = pages
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    isolated deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    override func loadView() {
        let root = MacDiscoverRootView()
        root.onEnter = { [weak self] in self?.enter() }
        view = root
        scroll.documentView = document
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = true
        scroll.contentView.postsBoundsChangedNotifications = true
        for part in [backdrop, clear, scroll, chips, browse, results, trouble] { root.addSubview(part) }
        for part in [notice, waiting, stage, prompt, foot, sources] { document.addSubview(part) }
        for part in [results, trouble, notice, waiting, stage, prompt] { part.isHidden = true }
        wire()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        model.onChange = { [weak self] in self?.render() }
        model.onTodayChange = { [weak self] in self?.showToday() }
        observe(NSView.boundsDidChangeNotification, from: scroll.contentView) { $0.scrolled() }
        observe(PreviewPlayer.didChange) { $0.followPreview() }
        observe(.flaccySearchQueryChanged) { $0.search() }
        observe(.flaccySectionDidChange) { $0.search() }
        observe(NSApplication.didBecomeActiveNotification) { page in if page.view.window?.isVisible == true { page.model.open() } }
        render()
    }

    private func observe(_ name: Notification.Name, from object: Any? = nil, _ work: @escaping @MainActor @Sendable (MacDiscoverViewController) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self.map(work) }
        })
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        FlaccyLifestream.opened(.discover)
        model.open()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        PreviewPlayer.shared.stop()
    }

    private func wire() {
        chips.clearChipID = Self.everything
        chips.onSelectChip = { [weak self] id in self?.narrow(to: Discover.Family.allCases.first { "\($0)" == id }) }
        browse.onClick = { [weak self] in self?.actions.open(.everything) }
        foot.onClick = { [weak self] in self?.actions.open(.everything) }
        notice.onRetry = { [weak self] in self?.model.open(anew: true) }
        trouble.onPress = { [weak self] in
            self?.model.open(anew: true)
            self?.render()
        }
        prompt.onPress = { [weak self] button in
            guard let self else { return }
            if lines.contains([.locked]) { actions.showPlans() } else { actions.addMusic(from: button) }
        }
        stage.delegate = actions
        let card = stage.today
        card.onClick = { [weak self] in self?.withToday { $0.open($1) } }
        card.onMain = { [weak self] in self?.withToday { $0.press($1, at: DiscoverStore.shared.standing(of: $1)) } }
        card.onGet = { [weak self] button in self?.withToday { $0.get($1, from: button) } }
        card.onPreview = { [weak self] in self?.model.today?.togglePreviews() }
        card.menuProvider = { [weak self, weak card] in
            guard let self, let card, let album = model.today?.album else { return nil }
            return actions.menu(for: album, from: card)
        }
        card.onPicture = { [weak self] picture in
            guard let self, let album = model.today?.album else { return }
            backdrop.show(picture, key: "discover \(album.id)")
        }
    }

    private func withToday(_ work: (MacDiscoverActions, Discover.Album) -> Void) {
        model.today.map { work(actions, $0.album) }
    }

    private func narrow(to family: Discover.Family?) {
        actions.family = family
        model.narrow(to: family)
    }

    private func scrolled() {
        let offset = scroll.contentView.bounds.minY
        backdrop.frame = CGRect(x: 0, y: -max(offset, 0), width: view.bounds.width, height: MacHomeBackdropView.height)
    }
}

/// Where everything stands.
extension MacDiscoverViewController {

    override func viewDidLayout() {
        super.viewDidLayout()
        let (size, safe) = (view.bounds.size, view.safeAreaInsets)
        guard size.width > 0 else { return }
        clear.frame = view.bounds
        let top = safe.top + Self.bar.top
        let below = top + Self.bar.height + Self.bar.gap
        scroll.frame = CGRect(x: 0, y: below, width: size.width, height: max(size.height - below, 0))
        results.frame = CGRect(x: 0, y: safe.top, width: size.width, height: max(size.height - safe.top, 0))
        trouble.frame = CGRect(x: 0, y: safe.top, width: size.width, height: max(size.height - safe.top - safe.bottom, 0))
        skeleton?.frame = scroll.frame
        scrolled()
        let fresh = CGSize(width: scroll.contentView.bounds.width, height: max(size.height - below - safe.bottom, 0))
        guard fresh != room else { return }
        room = fresh
        front = Discover.Front(width: room.width, height: room.height)
        layBar(at: top)
        render()
    }

    private func layBar(at top: CGFloat) {
        guard let front else { return }
        let isReversed = view.userInterfaceLayoutDirection == .rightToLeft
        let link = browse.fittingSize
        let words = view.bounds.width - 2 * front.margin - link.width - 20
        chips.frame = CGRect(x: isReversed ? front.margin + link.width + 20 : front.margin, y: top, width: words, height: Self.bar.height)
        browse.frame = CGRect(
            x: isReversed ? front.margin : view.bounds.width - front.margin - link.width, y: top + (Self.bar.height - link.height) / 2, width: link.width, height: link.height
        )
    }

    private func render() {
        guard let front else { return }
        showState()
        guard model.state == .ready, let edition = model.edition else { return }
        showChips()
        lines = model.lines(on: front).map { $0.filter { $0 != .chips } }.filter { !$0.isEmpty }
        let blocks = Set(lines.joined())
        notice.isHidden = !blocks.contains(.notice)
        waiting.isHidden = !blocks.contains(.waiting)
        stage.isHidden = !blocks.contains(.today)
        prompt.isHidden = blocks.isDisjoint(with: [.locked, .unknown])
        notice.show(model.notice ?? "")
        if !prompt.isHidden { prompt.show(blocks.contains(.locked) ? model.lockedPrompt : model.unknownPrompt) }
        stage.show(model.stage(on: front), on: front, in: edition.world, model.person, model.day)
        showToday()
        foot.title = String(localized: "Browse All \(edition.world.count(in: model.family)) Albums")
        sources.show(DiscoverSources.page, colour: .tertiaryLabelColor, link: .secondaryLabelColor)
        showShelves(edition)
        place()
    }

    private func showToday() {
        guard let album = model.today?.album, let words = model.todaysWords else { return }
        stage.today.show(words, of: album)
    }

    private func showChips() {
        if families != model.page.families {
            families = model.page.families
            let named = model.page.families.map { FilterChip(id: "\($0)", title: DiscoverCopy.family($0), icon: "") }
            chips.configure(chips: [FilterChip(id: Self.everything, title: DiscoverCopy.all, icon: "")] + named, selected: chip)
        } else {
            chips.setSelected(id: chip)
        }
    }

    private var chip: String { model.family.map { "\($0)" } ?? Self.everything }

    private func showShelves(_ edition: DiscoverEdition) {
        guard let front else { return }
        let (cover, gap) = front.shelf(between: MacDiscoverShelfView.gap)
        var kept: [Discover.ShelfKind: MacDiscoverShelfView] = [:]
        for line in lines {
            for (place, block) in line.enumerated() {
                guard case .shelf(let kind) = block, let shelf = model.shelf(kind) else { continue }
                let view = shelves[kind] ?? makeShelf(kind)
                kept[kind] = view
                let lane = lane(place, of: line.count, on: front)
                view.show(MacDiscoverShelfView.Content(
                    title: DiscoverCopy.title(of: kind, in: edition.world), subtitle: DiscoverCopy.subtitle(of: kind, country: edition.country),
                    cards: shelf.cards, doors: shelf.doors, kind: kind, wall: shelf.doors.isEmpty ? .shelf(kind) : nil,
                    world: edition.world, person: model.person, day: model.day, cover: cover, gap: gap,
                    sides: (lane.leading, lane.trailing)
                ))
            }
        }
        for (kind, view) in shelves where kept[kind] == nil { view.removeFromSuperview() }
        shelves = kept
    }

    private func lane(_ place: Int, of count: Int, on front: Discover.Front) -> Discover.Front.Lane {
        front.lane(place, of: count, width: room.width, leading: front.margin, trailing: front.margin)
    }

    private func makeShelf(_ kind: Discover.ShelfKind) -> MacDiscoverShelfView {
        let view = MacDiscoverShelfView()
        view.delegate = actions
        view.onLeave = { [weak self] step, x in self?.walk(step, from: kind, at: x) }
        document.addSubview(view)
        return view
    }

    /// Puts every line under the one before it and makes the page as tall as they are together.
    private func place() {
        guard let front else { return }
        let isReversed = view.userInterfaceLayoutDirection == .rightToLeft
        let inner = room.width - 2 * front.margin
        let cover = front.shelf(between: MacDiscoverShelfView.gap).cover
        var y: CGFloat = 4
        for line in lines {
            var height: CGFloat = 0
            switch line[0] {
            case .notice:
                height = MacDiscoverNoticeView.height
                notice.frame = CGRect(x: front.margin, y: y, width: inner, height: height)
            case .waiting, .today:
                height = front.hasStage ? front.stageHeight : MacDiscoverTodayView.lyingHeight(inner, lines: front.lines)
                for part in [waiting, stage] { part.frame = CGRect(x: front.margin, y: y, width: inner, height: height) }
            case .locked, .unknown:
                height = prompt.height(in: inner)
                prompt.frame = CGRect(x: front.margin, y: y, width: inner, height: height)
            case .shelf:
                for (place, block) in line.enumerated() {
                    guard case .shelf(let kind) = block, let shelf = shelves[kind] else { continue }
                    let tall = MacDiscoverShelfView.height(cover: cover, holdsDoors: model.shelf(kind)?.doors.isEmpty == false)
                    let lane = lane(place, of: line.count, on: front)
                    shelf.frame = CGRect(x: isReversed ? room.width - lane.start - lane.width : lane.start, y: y, width: lane.width, height: tall)
                    height = max(height, tall)
                }
            case .browse:
                let size = foot.fittingSize
                height = size.height
                foot.frame = CGRect(x: isReversed ? room.width - front.margin - size.width : front.margin, y: y, width: size.width, height: height)
            case .sources:
                let width = min(inner, 760)
                height = sources.height(in: width)
                sources.frame = CGRect(x: isReversed ? room.width - front.margin - width : front.margin, y: y, width: width, height: height)
            case .chips: break
            }
            y += height + Self.gap(under: line[0])
        }
        document.setFrameSize(CGSize(width: room.width, height: y + 12))
    }

    private static func gap(under block: DiscoverPageModel.Block) -> CGFloat {
        switch block {
        case .notice: 10
        case .waiting, .today, .locked, .unknown: 28
        case .shelf: 14
        case .browse: 18
        case .chips, .sources: 0
        }
    }

    /// Puts the shape of the page up while its first files are on their way, or says why there is nothing.
    private func showState() {
        let isSearching = !results.isHidden
        let isReady = model.state == .ready
        for part in [scroll, chips, browse, backdrop] { part.isHidden = !isReady || isSearching }
        trouble.isHidden = true
        if case .failed(let failure) = model.state, !isSearching {
            let words = DiscoverPageModel.words(for: failure)
            trouble.isHidden = false
            trouble.show(symbol: failure == .unreachable ? "wifi.slash" : "exclamationmark.icloud", title: words.title, detail: words.detail, button: String(localized: "Try Again"))
        }
        guard model.state == .reading, !isSearching else {
            skeleton?.dismiss()
            skeleton = nil
            return
        }
        guard let front else { return }
        if skeleton == nil {
            let shape = MacDiscoverSkeletonView(frame: scroll.frame)
            view.addSubview(shape)
            shape.appear()
            skeleton = shape
        }
        skeleton?.show(front)
    }

    private func followPreview() {
        showToday()
        stage.followPreview()
        shelves.values.forEach { $0.followPreview() }
        results.followPreview()
    }
}

/// The search and the keys.
extension MacDiscoverViewController {

    /// Shows what the words in the toolbar find, over whatever page of Discover was open.
    private func search() {
        guard isViewLoaded, view.window != nil || results.isHidden == false else { return }
        let words = LibrarySearchState.query.trimmingCharacters(in: .whitespacesAndNewlines)
        results.search(words)
        guard results.isHidden != words.isEmpty else { return }
        results.isHidden = words.isEmpty
        if !words.isEmpty, let stack = parent as? ContentStackController, stack.topViewController !== self { stack.popToRoot() }
        showState()
    }

    /// Takes the keys to the first albums there are.
    private func enter() {
        guard results.isHidden else { return results.enter() }
        lines.lazy.compactMap { line in self.shelf(in: line, at: 0) }.first?.focus(nearest: 0)
    }

    private func shelf(in line: [DiscoverPageModel.Block], at x: CGFloat) -> MacDiscoverShelfView? {
        let found = line.compactMap { block in
            if case .shelf(let kind) = block { shelves[kind] } else { nil }
        }
        let here = document.convert(NSPoint(x: x, y: 0), from: nil).x
        return found.first { $0.frame.minX <= here && here < $0.frame.maxX } ?? found.first
    }

    /// Takes the keys from one shelf to the next line's, to the album nearest to where they were.
    private func walk(_ step: MacDiscoverTile.Step, from kind: Discover.ShelfKind, at x: CGFloat) {
        guard let line = lines.firstIndex(where: { $0.contains(.shelf(kind)) }) else { return }
        let others = step == .up ? Array(lines[..<line].reversed()) : Array(lines[(line + 1)...])
        guard let next = others.lazy.compactMap({ self.shelf(in: $0, at: x) }).first else { return }
        next.scrollToVisible(next.bounds)
        next.focus(nearest: x)
    }

    #if DEBUG
    /// Puts a chip on, for a capture.
    func demoNarrow(to family: Discover.Family?) { narrow(to: family) }

    /// Moves the page down by a share of its length, for a capture.
    func demoScroll(to share: CGFloat) {
        let clip = scroll.contentView
        let end = document.frame.height + clip.contentInsets.bottom - clip.bounds.height
        clip.scroll(to: NSPoint(x: 0, y: max(end, 0) * share))
        scroll.reflectScrolledClipView(clip)
    }

    var demoActions: MacDiscoverActions { actions }
    #endif
}

/// An empty scroll view behind a page whose own lists begin under a bar that stays. AppKit leaves a toolbar clear over a
/// scroll view at its top and paints it over anything else, which would cut the page's colours off in a line.
final class MacDiscoverClearToolbarView: NSScrollView {

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        drawsBackground = false
        hasVerticalScroller = false
        verticalScrollElasticity = .none
        automaticallyAdjustsContentInsets = true
        documentView = FlippedView()
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Keeps the empty page as tall as the room under the toolbar and at its top.
    override func layout() {
        super.layout()
        let room = NSSize(width: contentView.bounds.width, height: max(bounds.height - contentInsets.top - contentInsets.bottom, 0))
        documentView?.setFrameSize(room)
        contentView.scroll(to: NSPoint(x: 0, y: -contentInsets.top))
        reflectScrolledClipView(contentView)
    }
}

/// The page's own ground, which takes the keys when nothing on it has them and hands them to the first albums.
final class MacDiscoverRootView: NSView {

    var onEnter: (() -> Void)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.specialKey == .downArrow || event.specialKey == .tab { onEnter?() } else { super.keyDown(with: event) }
    }
}
