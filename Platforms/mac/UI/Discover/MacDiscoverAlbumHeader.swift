import AppKit
import FlaccyCore

/// The head of an album's page on the Mac: its cover, who made it, what the critics gave it, where it stands with the
/// person, and what can be done with it. On a big window it stays while the columns under it scroll.
final class MacDiscoverAlbumHeader: MacDiscoverPart {

    private static let gap: CGFloat = 26

    let cover = MacDiscoverCoverView(radius: 14, hasShadow: true)
    let more = MacHomeCircleButton(symbol: "ellipsis", label: String(localized: "More"), style: .glass, diameter: MacDiscoverActionRow.height)
    private let title = MacDiscoverText.label(30, .bold, .white, lines: 2)
    private let artist = MacDiscoverArtistLink()
    private var known: [String] = []
    private let facts = MacDiscoverText.label(14, .regular, .white.withAlphaComponent(0.72), lines: 2)
    private let genres = MacDiscoverText.label(14, .regular, .white.withAlphaComponent(0.72))
    private let standing = MacDiscoverText.label(14, .semibold, .white)
    private let score = MacDiscoverScoreView(isTrailing: true)
    private let actions = MacDiscoverActionRow()

    var onArtist: (() -> Void)? {
        get { artist.onClick }
        set { artist.onClick = newValue }
    }
    var onMain: (() -> Void)? {
        get { actions.onMain }
        set { actions.onMain = newValue }
    }
    var onGet: ((NSView) -> Void)? {
        get { actions.onGet }
        set { actions.onGet = newValue }
    }
    var onPreview: (() -> Void)? {
        get { actions.onPreview }
        set { actions.onPreview = newValue }
    }

    init() {
        super.init(nil)
        isHidden = false
        cover.cast(0.5)
        for view in [cover, title, artist, facts, genres, standing, score, actions, more] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Tab comes to what there is to do with the album, and the artist is an arrow away.
    override var first: (any MacKeyTarget)? { MacKeysGround.targets(on: actions).first }

    #if DEBUG
    /// Presses Get It, for a capture.
    func demoGet() { actions.demoGet() }
    #endif

    /// How wide the cover is on a page `width` wide.
    private static func side(in width: CGFloat) -> CGFloat {
        width >= 820 ? 212 : width >= 560 ? 172 : 128
    }

    func show(_ model: DiscoverAlbumModel, accent: NSColor) {
        let (album, details) = (model.album, model.details)
        cover.show(album, side: 212)
        title.stringValue = album.title
        artist.show(album.credit, colour: accent)
        known = DiscoverCopy.facts(album, details)
        facts.stringValue = known.joinedByDots()
        genres.stringValue = model.world.map { world in album.genres.map { world.catalog.genres[$0].name }.joinedByDots() } ?? ""
        let place = model.standing
        standing.stringValue = DiscoverCopy.standing(place, of: album.songs) ?? ""
        standing.textColor = accent
        let reviews = max(details?.critics?.count ?? 0, album.reviews)
        score.show(album.score, reviews: reviews > 0 ? DiscoverCopy.reviews(reviews) : "")
        actions.show(place, canPreview: !model.clips.isEmpty, isPreviewing: model.isPlaying, canGet: model.isToBeBettered)
        for label in [facts, genres, standing] { label.isHidden = label.stringValue.isEmpty }
    }

    override func arrange(in width: CGFloat) -> CGFloat {
        let side = Self.side(in: width)
        put(cover, 0, 0, CGSize(width: side, height: side), in: width)
        let start = side + Self.gap
        let mark = score.width
        let words = width - start - (mark > 0 ? mark + 24 : 0)
        if mark > 0 { put(score, width - mark, 2, CGSize(width: mark, height: MacDiscoverScoreView.height), in: width) }
        var y: CGFloat = 0
        let name = MacDiscoverText.height(of: title, in: words)
        put(title, start, y, CGSize(width: words, height: name), in: width)
        y += name + 3
        let maker = artist.size(in: words)
        put(artist, start, y, maker, in: width)
        y += maker.height + 6
        facts.stringValue = DiscoverCopy.line(known) { line in
            (line as NSString).size(withAttributes: [.font: facts.font as Any]).width <= words
        }
        for label in [facts, genres, standing] where !label.isHidden {
            if label === standing { y += 5 }
            let height = MacDiscoverText.height(of: label, in: words)
            put(label, start, y, CGSize(width: words, height: height), in: width)
            y += height + 2
        }
        let row = max(y + 12, side - MacDiscoverActionRow.height)
        put(actions, start, row, CGSize(width: actions.width, height: MacDiscoverActionRow.height), in: width)
        put(more, start + actions.width + 8, row, CGSize(width: MacDiscoverActionRow.height, height: MacDiscoverActionRow.height), in: width)
        actions.needsLayout = true
        return row + MacDiscoverActionRow.height
    }
}

/// Who made the album, as the way to their page.
private final class MacDiscoverArtistLink: MacDiscoverTile {

    private let label = MacDiscoverText.label(19, .semibold, .white)
    private var colour = NSColor.white

    init() {
        super.init(frame: .zero)
        label.setAccessibilityElement(false)
        addSubview(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.link)
        toolTip = String(localized: "Go to Artist")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    func show(_ credit: String, colour: NSColor) {
        self.colour = colour
        label.stringValue = credit
        setAccessibilityLabel(credit)
        stateDidChange()
    }

    func size(in width: CGFloat) -> CGSize {
        CGSize(width: min(MacDiscoverText.width(of: label), width), height: MacDiscoverText.height(label.font))
    }

    override func layout() {
        super.layout()
        label.place(x: 0, y: 0, width: bounds.width, height: bounds.height)
    }

    override func stateDidChange() {
        label.textColor = isPressed ? colour.withAlphaComponent(0.6) : isHovered ? .white : colour
    }
}

/// Says that the reviews, the songs and the credits are on their way, or why they are not coming.
final class MacDiscoverStatusPart: MacDiscoverPart {

    private let spinner = NSProgressIndicator()
    private let label = MacDiscoverText.label(13.5, .regular, .white.withAlphaComponent(0.72), lines: 3)
    private let button = MacHomeLinkButton(title: String(localized: "Try Again"), color: .white)
    var onRetry: (() -> Void)? {
        get { button.onClick }
        set { button.onClick = newValue }
    }

    init() {
        super.init(nil)
        spinner.style = .spinning
        spinner.controlSize = .small
        for view in [spinner, label, button] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func show(_ model: DiscoverAlbumModel) {
        let isWaiting = model.isReading && model.details == nil
        isHidden = !isWaiting && model.failure == nil
        if isWaiting { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        spinner.isHidden = !isWaiting
        button.isHidden = isWaiting
        label.stringValue = isWaiting ? String(localized: "Reading its reviews, songs and credits") : model.failure.map(Self.words) ?? ""
    }

    private static func words(_ failure: DiscoverClient.Failure) -> String {
        switch failure {
        case .unreachable: String(localized: "Its reviews and credits need a connection.")
        case .server(let status): String(localized: "Its reviews and credits didn't come: the server gave an error (\(status)).")
        }
    }

    override func arrange(in width: CGFloat) -> CGFloat {
        let start: CGFloat = spinner.isHidden ? 0 : 26
        let link = button.isHidden ? CGSize.zero : button.fittingSize
        let words = min(MacDiscoverText.width(of: label), width - start - (link.width > 0 ? link.width + 14 : 0))
        let height = MacDiscoverText.height(of: label, in: words)
        put(spinner, 0, max((height - 16) / 2, 0), CGSize(width: 16, height: 16), in: width)
        put(label, start, 0, CGSize(width: words, height: height), in: width)
        put(button, start + words + 14, (height - link.height) / 2, link, in: width)
        return max(height, link.height)
    }
}
