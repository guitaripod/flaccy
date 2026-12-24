import AppKit
import FlaccyCore

/// What a search in Discover finds on the Mac: artists as capsules, the catalogue's albums on a wall under them, and after
/// those what only Apple's store has.
final class MacDiscoverSearchView: NSView {

    private static let lineGap: CGFloat = 22
    private static let headingHeight = MacDiscoverText.height(.systemFont(ofSize: 20, weight: .bold))

    private let model = DiscoverSearchModel()
    private let actions: MacDiscoverActions
    private let scroll = NSScrollView()
    private let document = FlippedView()
    private let artistsLabel = MacDiscoverText.label(20, .bold)
    private let albumsLabel = MacDiscoverText.label(20, .bold)
    private let storeLabel = MacDiscoverText.label(20, .bold)
    private let spinner = NSProgressIndicator()
    private let nothing = MacDiscoverText.label(20, .bold)
    private var artists: [MacDiscoverNameButton] = []
    private lazy var albums = MacDiscoverTiles(make: { MacDiscoverCardView() }, fill: { [weak self] in self?.fillAlbum($0, $1) })
    private lazy var elsewhere = MacDiscoverTiles(make: { MacDiscoverCardView() }, fill: { [weak self] in self?.fillElsewhere($0, $1) })
    private var observer: NSObjectProtocol?

    init(_ actions: MacDiscoverActions) {
        self.actions = actions
        super.init(frame: .zero)
        scroll.documentView = document
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = true
        addSubview(scroll)
        artistsLabel.stringValue = String(localized: "Artists")
        albumsLabel.stringValue = String(localized: "Albums")
        storeLabel.stringValue = String(localized: "More from the iTunes Store")
        nothing.stringValue = String(localized: "No Results")
        nothing.alignment = .center
        nothing.textColor = .secondaryLabelColor
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        for view in [artistsLabel, albumsLabel, storeLabel, albums, elsewhere] { document.addSubview(view) }
        for view in [spinner, nothing] { addSubview(view) }
        albums.onLeave = { [weak self] step, _ in if step == .down { self?.elsewhere.focus(0) } }
        elsewhere.onLeave = { [weak self] step, _ in
            guard let self, step == .up, albums.count > 0 else { return }
            albums.focus(albums.count - 1)
        }
        model.onChange = { [weak self] in self?.render() }
        observer = NotificationCenter.default.addObserver(forName: DiscoverStore.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.followPreview() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    isolated deinit { observer.map(NotificationCenter.default.removeObserver) }

    override var isFlipped: Bool { true }

    func search(_ words: String) {
        let isAnother = words != model.text
        model.search(words)
        guard isAnother else { return }
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        render()
    }

    /// Takes the keys to the first album there is.
    func enter() {
        albums.count > 0 ? albums.focus(0) : elsewhere.focus(0)
    }

    /// Shows again what a preview or the person's own library changed.
    func followPreview() {
        guard !isHidden else { return }
        albums.refresh()
        elsewhere.refresh()
    }

    private func render() {
        artists.forEach { $0.removeFromSuperview() }
        artists = model.found.world.map { world in
            model.found.artists.map { place in
                let button = MacDiscoverNameButton(world.catalog.artists[place].name, DiscoverCopy.albums(world.albums(of: place).count))
                button.onClick = { [weak self] in self?.actions.open(.artist(place)) }
                document.addSubview(button)
                return button
            }
        } ?? []
        let isEmpty = model.found.isEmpty && !model.text.isEmpty
        nothing.isHidden = !isEmpty || model.isAsking
        if isEmpty, model.isAsking { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        spinner.frame = NSRect(x: bounds.midX - 8, y: bounds.height * 0.4, width: 16, height: 16)
        nothing.place(x: 24, y: bounds.height * 0.4, width: bounds.width - 48, height: Self.headingHeight)
        let width = scroll.contentView.bounds.width
        guard width > 0 else { return }
        let grid = Discover.Grid(width: width, hasFilters: false)
        var y: CGFloat = 14
        y = layArtists(from: y, width, grid)
        y = lay(albums, model.found.albums.count, under: albumsLabel, from: y, width, grid)
        y = lay(elsewhere, model.found.elsewhere.count, under: storeLabel, from: y, width, grid)
        document.setFrameSize(NSSize(width: width, height: y))
    }

    private var isReversed: Bool { userInterfaceLayoutDirection == .rightToLeft }

    private func heading(_ label: NSTextField, at y: CGFloat, _ width: CGFloat, _ grid: Discover.Grid) {
        label.place(x: grid.margin, y: y, width: width - 2 * grid.margin, height: Self.headingHeight)
    }

    private func layArtists(from top: CGFloat, _ width: CGFloat, _ grid: Discover.Grid) -> CGFloat {
        artistsLabel.isHidden = artists.isEmpty
        guard !artists.isEmpty else { return top }
        heading(artistsLabel, at: top, width, grid)
        let room = width - 2 * grid.margin
        var (x, y) = (CGFloat.zero, top + Self.headingHeight + 10)
        for button in artists {
            let wide = min(button.width, room)
            if x > 0, x + wide > room { (x, y) = (0, y + MacDiscoverNameButton.height + 8) }
            button.frame = NSRect(x: isReversed ? width - grid.margin - x - wide : grid.margin + x, y: y, width: wide, height: MacDiscoverNameButton.height)
            x += wide + 8
        }
        return y + MacDiscoverNameButton.height + 26
    }

    private func lay(_ tiles: MacDiscoverTiles, _ count: Int, under label: NSTextField, from top: CGFloat, _ width: CGFloat, _ grid: Discover.Grid) -> CGFloat {
        label.isHidden = count == 0
        tiles.isHidden = count == 0
        if count > 0 { heading(label, at: top, width, grid) }
        let below = top + Self.headingHeight + 10
        tiles.frame = NSRect(x: 0, y: below, width: width, height: tiles.frame.height)
        tiles.show(count, MacDiscoverTiles.Plan(
            columns: grid.columns, tile: CGSize(width: grid.cover, height: MacDiscoverCardView.height(side: grid.cover)), gap: grid.gap, lineGap: Self.lineGap,
            sides: (grid.margin, grid.margin), ends: (2, 28)
        ))
        guard count > 0 else { return top }
        let size = tiles.size(in: width)
        tiles.setFrameSize(size)
        tiles.setAccessibilityLabel(label.stringValue)
        return below + size.height
    }

    private func fillAlbum(_ tile: MacDiscoverTile, _ index: Int) {
        guard let world = model.found.world, let card = tile as? MacDiscoverCardView, model.found.albums.indices.contains(index) else { return }
        let place = model.found.albums[index]
        fill(card, DiscoverCardLook(Discover.Card(album: place), on: nil, in: world, model.person, model.day))
    }

    private func fillElsewhere(_ tile: MacDiscoverTile, _ index: Int) {
        guard let card = tile as? MacDiscoverCardView, model.found.elsewhere.indices.contains(index) else { return }
        let album = model.found.elsewhere[index]
        fill(card, DiscoverCardLook(unlisted: album, at: model.standing(of: album)))
    }

    private func fill(_ card: MacDiscoverCardView, _ look: DiscoverCardLook) {
        let album = look.album
        card.show(look)
        card.isHeard = actions.isHeard(album)
        card.onClick = { [weak self] in self?.actions.open(album) }
        card.onCorner = { [weak self] in self.map { $0.actions.press(album, at: $0.model.standing(of: album)) } }
        card.onHear = { [weak self] in self?.actions.hear(album) }
        card.menuProvider = { [weak self, weak card] in card.flatMap { self?.actions.menu(for: album, from: $0) } }
    }
}

/// An artist in a capsule: their name and how much of them there is.
final class MacDiscoverNameButton: MacDiscoverTile {

    static let height: CGFloat = 34
    private let icon = NSImageView()
    private let nameLabel = MacDiscoverText.label(13.5, .semibold)
    private let countLabel = MacDiscoverText.label(12, .regular, .secondaryLabelColor)

    init(_ name: String, _ count: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Self.height / 2
        icon.image = MacSymbolImage.configured("music.mic", pointSize: 12, weight: .semibold)
        icon.contentTintColor = .secondaryLabelColor
        icon.imageScaling = .scaleNone
        nameLabel.stringValue = name
        countLabel.stringValue = count
        for view in [icon, nameLabel, countLabel] {
            view.setAccessibilityElement(false)
            addSubview(view)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(name), \(count)")
        stateDidChange()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var ringRadius: CGFloat { Self.height / 2 }

    var width: CGFloat { 14 + 16 + 7 + MacDiscoverText.width(of: nameLabel) + 8 + MacDiscoverText.width(of: countLabel) + 16 }

    override func layout() {
        super.layout()
        let isReversed = userInterfaceLayoutDirection == .rightToLeft
        func put(_ x: CGFloat, _ width: CGFloat) -> CGFloat { isReversed ? bounds.width - x - width : x }
        let count = MacDiscoverText.width(of: countLabel)
        let name = min(MacDiscoverText.width(of: nameLabel), bounds.width - 61 - count)
        let (tall, low) = (MacDiscoverText.height(nameLabel.font), MacDiscoverText.height(countLabel.font))
        icon.frame = NSRect(x: put(14, 16), y: (bounds.height - 16) / 2, width: 16, height: 16)
        nameLabel.place(x: put(37, name), y: (bounds.height - tall) / 2, width: name, height: tall)
        countLabel.place(x: put(37 + name + 8, count), y: (bounds.height - low) / 2, width: count, height: low)
    }

    override func stateDidChange() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = MacColors.fill(isPressed ? 0.22 : isHovered ? 0.17 : 0.1, light: isPressed ? 0.16 : isHovered ? 0.11 : 0.06).cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        stateDidChange()
    }
}
