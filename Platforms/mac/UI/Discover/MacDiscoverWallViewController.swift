import AppKit
import FlaccyCore

/// A wall of albums on the Mac: a shelf in full, a prize's winners, a decade, everything by an artist, or everything there
/// is. Its filters stand in a column of their own where there is room and behind a button where there is not.
final class MacDiscoverWallViewController: NSViewController {

    /// Where the name of the wall starts, under the Back button that floats over it.
    private static let top: CGFloat = 56
    /// How much of the room beside the first cover belongs to the covers, so nothing that reaches past one is cut.
    private static let shoulder: CGFloat = 14
    private static let lineGap: CGFloat = 22

    private let model: DiscoverWallModel
    private let pages: MacDiscoverPages
    private lazy var actions = MacDiscoverActions(host: self, pages: pages)
    private let heading = MacDiscoverText.label(26, .bold)
    private let detail = MacDiscoverText.label(13, .regular, .secondaryLabelColor)
    private let sort = NSPopUpButton()
    private let filterButton = GlassCapsuleButton(title: String(localized: "Filters"), symbolName: "line.3.horizontal.decrease")
    private let artistButton = GlassCapsuleButton(title: String(localized: "Go to Artist"), symbolName: "music.mic")
    private let filters = MacDiscoverFiltersView()
    private let clear = MacDiscoverClearToolbarView()
    private let scroll = NSScrollView()
    private lazy var tiles = MacDiscoverTiles(make: { MacDiscoverCardView() }, fill: { [weak self] in self?.fill($0, $1) })
    private let spinner = NSProgressIndicator()
    private let nothing = MacDiscoverTroubleView()
    private var popover: NSPopover?
    private var grid: Discover.Grid?
    private var observer: NSObjectProtocol?

    init(_ wall: DiscoverWall, family: Discover.Family?, pages: MacDiscoverPages) {
        model = DiscoverWallModel(wall, family: family)
        self.pages = pages
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    isolated deinit { observer.map(NotificationCenter.default.removeObserver) }

    override func loadView() {
        let root = MacDiscoverRootView()
        root.onEnter = { [weak self] in self?.tiles.focus(0) }
        view = root
        scroll.documentView = tiles
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        for part in [clear, scroll, filters, heading, detail, artistButton, filterButton, sort, nothing, spinner] { root.addSubview(part) }
        nothing.show(symbol: "line.3.horizontal.decrease.circle", title: String(localized: "No Album Fits These Filters"), detail: "", button: String(localized: "Clear Filters"))
        nothing.isHidden = true
        wire()
    }

    private func wire() {
        sort.addItems(withTitles: Discover.Sort.allCases.map(DiscoverCopy.sort))
        sort.setAccessibilityLabel(String(localized: "Sort By"))
        sort.toolTip = String(localized: "Sort By")
        sort.target = self
        sort.action = #selector(sortPicked)
        filters.onChoose = { [weak self] in self?.choose($0) }
        filterButton.onClick = { [weak self] in self?.showFilters() }
        nothing.onPress = { [weak self] in self?.choose(Discover.Filter()) }
        artistButton.isHidden = artist == nil
        artistButton.onClick = { [weak self] in
            guard let self, let artist else { return }
            actions.openArtist(artist.name, id: artist.id.isEmpty ? nil : artist.id)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        actions.family = model.filter.family
        model.onChange = { [weak self] in self?.render() }
        observer = NotificationCenter.default.addObserver(forName: PreviewPlayer.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tiles.refresh() }
        }
        render()
    }

    private var artist: Discover.Artist? {
        guard case .artist(let place) = model.wall else { return nil }
        return model.world?.catalog.artists[place]
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        place()
    }

    private func render() {
        heading.stringValue = model.title
        let about = model.kind.map { DiscoverCopy.subtitle(of: $0, country: DiscoverStore.shared.edition?.country ?? "") }
        detail.stringValue = [about, model.isHung ? model.summary : nil].compactMap(\.self).joined(separator: " \u{00B7} ")
        sort.selectItem(at: Discover.Sort.allCases.firstIndex(of: model.sort) ?? 0)
        let count = model.filter.count
        filterButton.title = count > 0 ? "\(String(localized: "Filters")) \u{00B7} \(count.formatted())" : String(localized: "Filters")
        if model.isHung { spinner.stopAnimation(nil) } else { spinner.startAnimation(nil) }
        nothing.isHidden = !model.isHung || !model.cards.isEmpty
        filters.show(model)
        (popover?.contentViewController as? MacDiscoverFiltersViewController)?.render()
        grid = nil
        place()
    }

    /// Lays the wall out for the room it has. The covers are filled again only when that or what hangs there changed.
    private func place() {
        let (size, safe) = (view.bounds.size, view.safeAreaInsets)
        guard size.width > 0 else { return }
        clear.frame = view.bounds
        let fresh = Discover.Grid(width: size.width)
        let isReversed = view.userInterfaceLayoutDirection == .rightToLeft
        func put(_ part: NSView, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
            let x = isReversed ? size.width - x - width : x
            if let label = part as? NSTextField, !(part is NSButton) {
                label.place(x: x, y: y, width: width, height: height)
            } else {
                part.frame = NSRect(x: x, y: y, width: width, height: height)
            }
        }
        filterButton.isHidden = fresh.filters > 0
        filters.isHidden = fresh.filters == 0
        let top = safe.top + Self.top
        var end = size.width - fresh.margin
        for control in [sort, filterButton, artistButton] where !control.isHidden {
            let wide = control.fittingSize
            put(control, end - wide.width, top + (32 - wide.height) / 2, wide.width, wide.height)
            end -= wide.width + 10
        }
        let tall = MacDiscoverText.height(heading.font)
        put(heading, fresh.margin, top, end - fresh.margin - 6, tall)
        let low = MacDiscoverText.height(detail.font)
        put(detail, fresh.margin, top + tall + 1, size.width - 2 * fresh.margin, low)
        let below = top + tall + 1 + low + 14
        let height = max(size.height - below, 0)
        put(filters, fresh.margin, below, fresh.filters, height)
        let aside = fresh.filters > 0 ? fresh.filters + 32 : 0
        let start = fresh.margin + aside - Self.shoulder
        put(scroll, start, below, size.width - start, height)
        for view in [scroll, filters] {
            view.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: safe.bottom, right: 0)
            view.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: safe.bottom, right: 0)
        }
        put(nothing, start, below, size.width - start - fresh.margin, max(height - safe.bottom, 0))
        spinner.frame = NSRect(x: start + (size.width - start) / 2 - 8, y: below + height * 0.35, width: 16, height: 16)
        guard fresh != grid || tiles.frame.width != scroll.contentView.bounds.width else { return }
        grid = fresh
        hang(fresh)
    }

    private func hang(_ grid: Discover.Grid) {
        let width = scroll.contentView.bounds.width
        let tile = CGSize(width: grid.cover, height: MacDiscoverCardView.height(side: grid.cover))
        let used = CGFloat(grid.columns) * grid.cover + CGFloat(grid.columns - 1) * grid.gap
        tiles.setFrameSize(NSSize(width: width, height: tiles.frame.height))
        tiles.show(model.cards.count, MacDiscoverTiles.Plan(
            columns: grid.columns, tile: tile, gap: grid.gap, lineGap: Self.lineGap, sides: (Self.shoulder, max(width - Self.shoulder - used, 0)), ends: (4, 28)
        ))
        tiles.setFrameSize(tiles.size(in: width))
        tiles.setAccessibilityLabel(model.title)
    }

    private func fill(_ tile: MacDiscoverTile, _ index: Int) {
        guard let world = model.world, let card = tile as? MacDiscoverCardView, model.cards.indices.contains(index) else { return }
        let album = model.cards[index].album
        card.show(DiscoverCardLook(model.cards[index], on: model.kind, in: world, model.person, model.day))
        card.isHeard = actions.isHeard(album)
        card.onClick = { [weak self] in self?.actions.open(album) }
        card.onCorner = { [weak self] in self?.actions.pressCorner(of: album) }
        card.onHear = { [weak self] in self?.actions.hear(album) }
        card.menuProvider = { [weak self, weak card] in card.flatMap { self?.actions.menu(for: album, from: $0) } }
    }

    @objc private func sortPicked() {
        model.choose(Discover.Sort.allCases[max(sort.indexOfSelectedItem, 0)])
        toTop()
    }

    private func choose(_ filter: Discover.Filter) {
        actions.family = filter.family
        model.choose(filter)
        toTop()
    }

    private func toTop() {
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func showFilters() {
        let page = MacDiscoverFiltersViewController(model)
        page.onChoose = { [weak self] in self?.choose($0) }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = page
        popover.show(relativeTo: filterButton.bounds, of: filterButton, preferredEdge: .minY)
        self.popover = popover
    }

    #if DEBUG
    /// Opens the filters of a window without a column for them, for a capture.
    func demoShowFilters() { if !filterButton.isHidden { showFilters() } }

    /// Moves the wall down by a share of its length, for a capture.
    func demoScroll(to share: CGFloat) {
        let end = tiles.frame.height + scroll.contentInsets.bottom - scroll.contentView.bounds.height
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(end, 0) * share))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
    #endif
}
