import AppKit
import FlaccyCore

/// An album's page on the Mac, whether or not the library has it: one page from top to bottom in a small window, and in a
/// big one a head that stays over two to five columns that each scroll on their own.
final class MacDiscoverAlbumViewController: NSViewController {

    /// Where the page starts, under the Back button that floats over it.
    private static let top: CGFloat = 56
    /// The narrowest page whose lists stand in two columns.
    private static let leastForLanes = 660.0
    /// How far a column of a big page reaches past what stands in it, for the light under a row and the ring of the keys.
    private static let reach: CGFloat = 12

    private let model: DiscoverAlbumModel
    private let pages: MacDiscoverPages
    private lazy var actions = MacDiscoverActions(host: self, pages: pages)
    private let backdrop = AmbientBackdropView()
    private let clear = MacDiscoverClearToolbarView()
    private let header = MacDiscoverAlbumHeader()
    private let status = MacDiscoverStatusPart()
    private let sources = MacDiscoverSourcesView.make()
    private let tracks = MacDiscoverTracksPart()
    private lazy var parts = makeParts()
    private var columns: [MacDiscoverColumn] = []
    private var sheet: Discover.Sheet?
    private var accent = NSColor.white
    private var observer: NSObjectProtocol?

    init(_ album: Discover.Album, pages: MacDiscoverPages) {
        model = DiscoverAlbumModel(album)
        self.pages = pages
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    isolated deinit { observer.map(NotificationCenter.default.removeObserver) }

    override func loadView() {
        view = MacKeysGround()
        view.appearance = NSAppearance(named: .darkAqua)
        view.addSubview(backdrop)
        view.addSubview(clear)
        backdrop.apply(ArtworkPaletteExtractor.fallbackPalette(seed: model.album.title), animated: false)
        header.cover.onPicture = { [weak self] picture in self?.takeColours(of: picture) }
        header.onArtist = { [weak self] in self.map { $0.actions.openArtist(of: $0.model.album) } }
        header.onMain = { [weak self] in self.map { $0.actions.press($0.model.album, at: $0.model.standing) } }
        header.onGet = { [weak self] button in self.map { $0.actions.get($0.model.album, from: button) } }
        header.onPreview = { [weak self] in self?.model.togglePreviews() }
        header.more.menuOnClick = { [weak self] in self?.menu() }
        status.onRetry = { [weak self] in self?.model.read() }
        tracks.onOwned = { [weak self] in self?.playOwned($0) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        model.onChange = { [weak self] in self?.render() }
        observer = NotificationCenter.default.addObserver(forName: PreviewPlayer.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.followPreview() }
        }
        model.read()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        FlaccyLifestream.opened(.discoverAlbum)
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        if model.isPlaying { PreviewPlayer.shared.stop() }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        backdrop.frame = view.bounds
        clear.frame = view.bounds
        arrange()
    }

    private func takeColours(of picture: CGImage) {
        let image = NSImage(cgImage: picture, size: .zero)
        ArtworkPaletteExtractor.palette(for: image, cacheKey: "discover\0\(model.album.id)", fallbackSeed: model.album.title) { [weak self] palette in
            guard let self else { return }
            backdrop.apply(palette, animated: view.window != nil)
            accent = palette.dominant.readableOnDark
            header.show(model, accent: accent)
        }
    }

    private func menu() -> NSMenu {
        let menu = actions.menu(for: model.album, from: header.more, isOnItsPage: true)
        guard let url = model.story?.url else { return menu }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: String(localized: "Read on Wikipedia"), systemImage: "book") { NSWorkspace.shared.open(url) })
        return menu
    }

    private func makeParts() -> [Discover.Section: MacDiscoverPart] {
        let people = MacDiscoverListPart(.people) { DiscoverAlbumLines.people($0) }
        people.onArtist = { [weak self] name in self?.actions.openArtist(name, id: nil) }
        let more = MacDiscoverOthersPart(.more) { model in (model.others, model.album.artists.first.flatMap { model.place == nil ? nil : .artist($0) }) }
        let near = MacDiscoverOthersPart(.near) { ($0.near, nil) }
        for shelf in [more, near] { shelf.delegate = actions }
        return [
            .you: MacDiscoverYouPart(), .critics: MacDiscoverCriticsPart(), .tracks: tracks, .story: MacDiscoverStoryPart(), .people: people,
            .world: MacDiscoverListPart(.world) { DiscoverAlbumLines.world($0) }, .honours: MacDiscoverListPart(.honours) { DiscoverAlbumLines.honours($0) },
            .details: MacDiscoverListPart(.details) { DiscoverAlbumLines.details($0) }, .more: more, .near: near,
        ]
    }

    /// Lays the page out for the room it has: anew when a window's size gives it other columns, and otherwise wider or
    /// narrower as it is.
    private func arrange() {
        let (size, safe) = (view.bounds.size, view.safeAreaInsets)
        guard size.width > 0 else { return }
        let fresh = Discover.Sheet(width: size.width, height: size.height - safe.top - safe.bottom)
        if sheet?.columns.map(\.sections) != fresh.columns.map(\.sections) || sheet?.margin != fresh.margin {
            build(fresh)
        }
        sheet = fresh
        place(fresh)
    }

    private func build(_ sheet: Discover.Sheet) {
        columns.forEach { $0.removeFromSuperview() }
        let isOnePage = sheet.columns.count == 1
        if !isOnePage { view.addSubview(header) }
        columns = sheet.columns.enumerated().map { place, column in
            let parts = column.sections.compactMap { self.parts[$0] }
            for part in parts { part.isRoomy = !isOnePage }
            let head: [MacDiscoverPart] = isOnePage ? [header, status] : place == 0 ? [status] : []
            return MacDiscoverColumn(head + parts, sources: place == sheet.columns.count - 1 ? sources : nil, margin: isOnePage ? sheet.margin : Self.reach)
        }
        columns.forEach { view.addSubview($0) }
        show()
    }

    private func place(_ sheet: Discover.Sheet) {
        let (size, safe) = (view.bounds.size, view.safeAreaInsets)
        let isReversed = view.userInterfaceLayoutDirection == .rightToLeft
        let isOnePage = sheet.columns.count == 1
        for column in columns {
            let insets = NSEdgeInsets(top: isOnePage ? safe.top : 0, left: 0, bottom: safe.bottom, right: 0)
            column.contentInsets = insets
            column.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: safe.bottom, right: 0)
        }
        for part in parts.values { part.lanes = sheet.columns.count == 1 && sheet.columns[0].width >= Self.leastForLanes ? 2 : 1 }
        guard !isOnePage else {
            for case let others as MacDiscoverOthersPart in parts.values { others.tall = 0 }
            columns[0].frame = view.bounds
            columns[0].top = Self.top
            columns[0].lay()
            return
        }
        let head = header.arrange(in: size.width - 2 * sheet.margin)
        header.frame = NSRect(x: sheet.margin, y: safe.top + Self.top, width: size.width - 2 * sheet.margin, height: head)
        let below = header.frame.maxY + 22
        var x = sheet.margin
        for (place, column) in sheet.columns.enumerated() {
            for section in column.sections {
                (parts[section] as? MacDiscoverOthersPart)?.tall = column.isWall ? max(size.height - below, 1) / CGFloat(column.sections.count) : 0
            }
            let start = isReversed ? size.width - x - column.width : x
            columns[place].frame = NSRect(x: start - Self.reach, y: below, width: column.width + 2 * Self.reach, height: max(size.height - below, 0))
            columns[place].lay()
            x += column.width + sheet.gap
        }
    }

    /// Shows what is known by now and lays it out again, since most of it grows.
    private func render() {
        guard let sheet else { return }
        show()
        place(sheet)
    }

    private func show() {
        header.show(model, accent: accent)
        status.show(model)
        parts.values.forEach { $0.show(model) }
        sources.show(DiscoverSources.album(article: model.story?.url), colour: .white.withAlphaComponent(0.5), link: .white.withAlphaComponent(0.8))
    }

    private func followPreview() {
        header.show(model, accent: accent)
        tracks.followPreview()
        for case let shelf as MacDiscoverOthersPart in parts.values { shelf.followPreview() }
    }

    /// Plays the library's copy of the album from a song it has.
    private func playOwned(_ place: Int) {
        guard let album = model.shelved else { return }
        let key = ListenHistory.titleKey(model.lines[place].song.title)
        AudioPlayer.shared.play(album.tracks, startingAt: album.tracks.firstIndex { ListenHistory.titleKey($0.title) == key } ?? 0)
    }

    #if DEBUG
    /// Opens the places that have the album, for a capture.
    func demoGet() { header.demoGet() }

    /// Moves every column down by a share of its length, for a capture.
    func demoScroll(to share: CGFloat) {
        columns.forEach { $0.demoScroll(to: share) }
    }
    #endif
}
