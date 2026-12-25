import AppKit
import FlaccyCore

/// A part of an album's page on the Mac: its name over what it holds. It puts what it holds in place for a width and says
/// how tall that is, so a page is laid out before anything is drawn. One with nothing in it is no height at all.
class MacDiscoverPart: MacKeyGroup {

    let section: Discover.Section?
    let heading = MacDiscoverText.label(20, .bold, .white, lines: 2)
    /// Whether the part has a column to itself, where nothing needs folding away.
    var isRoomy = false
    /// How many columns its lines stand in: two on a page wide enough for both.
    var lanes = 1
    /// How far a row that scrolls sideways reaches past the part, to the edges of the page.
    var bleed: CGFloat = 0
    /// Called when it has grown or shrunk by itself, for its column to lay everything out again.
    var onResize: (() -> Void)?

    init(_ section: Discover.Section?) {
        self.section = section
        super.init(frame: .zero)
        isHidden = true
        guard section != nil else { return }
        heading.setAccessibilityRole(.staticText)
        addSubview(heading)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Shows what the page knows of it by now.
    func show(_ model: DiscoverAlbumModel) {
        section.map { heading.stringValue = DiscoverCopy.title(of: $0, for: model.album, artist: model.artist?.name) }
    }

    /// Puts everything in place in `width` and answers how tall the part is.
    func arrange(in width: CGFloat) -> CGFloat { 0 }

    /// Lays the heading and answers where what it names starts.
    func layHeading(in width: CGFloat) -> CGFloat {
        let height = MacDiscoverText.height(of: heading, in: width)
        heading.place(x: 0, y: 0, width: width, height: height)
        return height + 10
    }

    /// Puts a view into the part, mirrored for a page that is read from the right.
    func put(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ size: CGSize, in width: CGFloat) {
        let x = userInterfaceLayoutDirection == .rightToLeft ? width - x - size.width : x
        if let label = view as? NSTextField {
            label.place(x: x, y: y, width: size.width, height: size.height)
        } else {
            view.frame = NSRect(x: x, y: y, width: size.width, height: size.height)
        }
    }

    /// Lays lines in one column, or in two that read down the first and then the second. A line that names those under it
    /// never ends a column, and stands a little apart from those above.
    func layLines(_ lines: [any MacDiscoverLine], from top: CGFloat, in width: CGFloat, gap: CGFloat) -> CGFloat {
        let between: CGFloat = 36
        let wide = lanes > 1 ? (width - between) / 2 : width
        var half = lanes > 1 ? (lines.count + 1) / 2 : lines.count
        if half < lines.count, half > 0, lines[half - 1].isGroup { half -= 1 }
        var foot = top
        for (lane, range) in [0..<half, half..<lines.count].enumerated() {
            var y = top
            for place in range {
                if lines[place].isGroup, place > range.lowerBound { y += 9 }
                let height = lines[place].arrange(in: wide)
                put(lines[place], CGFloat(lane) * (wide + between), y, CGSize(width: wide, height: height), in: width)
                y += height + (place < range.upperBound - 1 ? gap : 0)
            }
            foot = max(foot, y)
        }
        return foot
    }
}

/// A line of a list on an album's page.
protocol MacDiscoverLine: NSView {
    /// Whether it names the lines under it.
    var isGroup: Bool { get }
    /// Puts what it holds in place in `width` and answers how tall it is.
    func arrange(in width: CGFloat) -> CGFloat
}

/// "214 plays · 6 of 9 albums in your library".
final class MacDiscoverYouPart: MacDiscoverPart {

    private let line = MacDiscoverText.label(14, .regular, .white.withAlphaComponent(0.8), lines: 3)

    init() {
        super.init(.you)
        addSubview(line)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func show(_ model: DiscoverAlbumModel) {
        super.show(model)
        guard let artist = model.artist, artist.standing.plays > 0 || artist.owned > 0 else { return isHidden = true }
        isHidden = false
        line.stringValue = DiscoverCopy.history(artist.standing, owned: artist.owned, of: artist.of)
    }

    override func arrange(in width: CGFloat) -> CGFloat {
        let y = layHeading(in: width) - 4
        let height = MacDiscoverText.height(of: line, in: width)
        put(line, 0, y, CGSize(width: width, height: height), in: width)
        return y + height
    }
}

/// Lines under a heading that fold after a few on a page they share, with a way to all of them.
class MacDiscoverFoldingPart: MacDiscoverPart {

    private let gap: CGFloat
    private let fewest: Int
    private var lines: [any MacDiscoverLine] = []
    private var isOpen = false
    private var more: MacHomeLinkButton?
    private var said = ""

    init(_ section: Discover.Section, fewest: Int, gap: CGFloat) {
        self.fewest = fewest
        self.gap = gap
        super.init(section)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func fill(_ fresh: [any MacDiscoverLine]) {
        lines.forEach { $0.removeFromSuperview() }
        lines = fresh
        lines.forEach(addSubview)
    }

    private func offer(_ words: String) -> MacHomeLinkButton {
        if let more, said == words { return more }
        more?.removeFromSuperview()
        let link = MacHomeLinkButton(title: words, color: .white)
        link.onClick = { [weak self] in
            self?.isOpen.toggle()
            self?.onResize?()
        }
        addSubview(link)
        (more, said) = (link, words)
        return link
    }

    override func arrange(in width: CGFloat) -> CGFloat {
        let canFold = !isRoomy && lines.count > fewest * lanes
        let count = canFold && !isOpen ? fewest * lanes : lines.count
        for (place, line) in lines.enumerated() { line.isHidden = place >= count }
        let y = layLines(Array(lines.prefix(count)), from: layHeading(in: width), in: width, gap: gap)
        guard canFold else {
            more?.isHidden = true
            return y
        }
        let link = offer(isOpen ? String(localized: "Show Less") : String(localized: "Show All"))
        link.isHidden = false
        put(link, 0, y + 10, link.fittingSize, in: width)
        return y + 10 + link.fittingSize.height
    }
}

/// What every publication gave the album, each with the length of its score, and the way to its review.
final class MacDiscoverCriticsPart: MacDiscoverFoldingPart {

    private var shown: Discover.Critics?

    init() { super.init(.critics, fewest: 6, gap: 0) }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func show(_ model: DiscoverAlbumModel) {
        super.show(model)
        guard let critics = model.details?.critics, !critics.reviews.isEmpty else { return isHidden = true }
        isHidden = false
        guard critics != shown else { return }
        shown = critics
        fill(critics.reviews.map(MacDiscoverReviewLine.init))
    }
}

/// A publication's verdict over a line as long as its score. With an address it opens the review.
private final class MacDiscoverReviewLine: MacDiscoverTile, MacDiscoverLine {

    private static let height: CGFloat = 42
    let isGroup = false
    private let by = MacDiscoverText.label(13.5, .regular, .white.withAlphaComponent(0.88))
    private let said = MacDiscoverText.label(13.5, .semibold, .white)
    private let bar = CALayer()
    private let fill = CALayer()
    private let score: Int?

    init(_ review: Discover.Review) {
        score = review.score
        super.init(frame: .zero)
        wantsLayer = true
        said.font = .monospacedDigitSystemFont(ofSize: 13.5, weight: .semibold)
        by.stringValue = review.by
        said.stringValue = review.verdict
        for label in [by, said] {
            label.setAccessibilityElement(false)
            addSubview(label)
        }
        bar.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
        fill.backgroundColor = NSColor.white.withAlphaComponent(0.7).cgColor
        for part in [bar, fill] {
            part.cornerRadius = 1.5
            part.isHidden = review.score == nil
            layer?.addSublayer(part)
        }
        setAccessibilityElement(true)
        setAccessibilityLabel("\(review.by), \(review.verdict)")
        setAccessibilityRole(.staticText)
        guard !review.url.isEmpty, let url = URL(string: review.url) else { return }
        setAccessibilityRole(.link)
        toolTip = url.host()
        onClick = { NSWorkspace.shared.open(url) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var ring: NSRect { bounds.insetBy(dx: -8, dy: 0) }

    override func resetCursorRects() {
        if onClick != nil { super.resetCursorRects() }
    }

    func arrange(in width: CGFloat) -> CGFloat { Self.height }

    override func layout() {
        super.layout()
        let isReversed = userInterfaceLayoutDirection == .rightToLeft
        let tall = MacDiscoverText.height(by.font)
        let verdict = MacDiscoverText.width(of: said)
        by.place(x: isReversed ? verdict + 10 : 0, y: 8, width: bounds.width - verdict - 10, height: tall)
        said.place(x: isReversed ? 0 : bounds.width - verdict, y: 8, width: verdict, height: tall)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bar.frame = NSRect(x: 0, y: 8 + tall + 6, width: bounds.width, height: 3)
        let length = bounds.width * CGFloat(min(max(score ?? 0, 1), 100)) / 100
        fill.frame = NSRect(x: isReversed ? bounds.width - length : 0, y: bar.frame.minY, width: length, height: 3)
        CATransaction.commit()
    }

    override func stateDidChange() {
        guard onClick != nil else { return }
        by.textColor = .white.withAlphaComponent(isHovered ? 1 : 0.88)
        fill.backgroundColor = NSColor.white.withAlphaComponent(isPressed ? 0.5 : isHovered ? 1 : 0.7).cgColor
    }
}

/// Lines of a name and what goes with it: who played what, where it charted, its honours and its details.
final class MacDiscoverListPart: MacDiscoverFoldingPart {

    private let read: (DiscoverAlbumModel) -> [DiscoverAlbumLines.Line]
    private var shown: [DiscoverAlbumLines.Line] = []
    var onArtist: ((String) -> Void)?

    init(_ section: Discover.Section, read: @escaping (DiscoverAlbumModel) -> [DiscoverAlbumLines.Line]) {
        self.read = read
        super.init(section, fewest: 8, gap: 7)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func show(_ model: DiscoverAlbumModel) {
        super.show(model)
        let lines = read(model)
        isHidden = lines.isEmpty
        guard lines != shown else { return }
        shown = lines
        fill(lines.map { line in
            MacDiscoverFactLine(line) { [weak self] in line.artist.map { self?.onArtist?($0) } }
        })
    }
}

/// A name and what goes with it, or a name over the lines it stands for.
private final class MacDiscoverFactLine: MacDiscoverTile, MacDiscoverLine {

    let isGroup: Bool
    private let name: NSTextField
    private let value = MacDiscoverText.label(13.5, .regular, .white.withAlphaComponent(0.66), lines: 0)

    init(_ line: DiscoverAlbumLines.Line, open: @escaping () -> Void) {
        isGroup = line.isGroup
        name = MacDiscoverText.label(isGroup ? 12 : 13.5, isGroup ? .semibold : .medium, .white.withAlphaComponent(isGroup ? 0.58 : 0.94), lines: 0)
        super.init(frame: .zero)
        name.stringValue = line.name
        value.stringValue = line.value
        for label in [name, value] {
            label.setAccessibilityElement(false)
            addSubview(label)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(line.artist == nil ? .staticText : .button)
        setAccessibilityLabel(line.value.isEmpty ? line.name : "\(line.name), \(line.value)")
        if line.artist != nil { onClick = open }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var ring: NSRect { bounds.insetBy(dx: -8, dy: -4) }

    override func resetCursorRects() {
        if onClick != nil { super.resetCursorRects() }
    }

    private func columns(_ width: CGFloat) -> (name: CGFloat, value: CGFloat) {
        isGroup ? (width, 0) : ((width * 0.42 - 12).rounded(), (width * 0.58).rounded())
    }

    func arrange(in width: CGFloat) -> CGFloat {
        let columns = columns(width)
        return max(MacDiscoverText.height(of: name, in: columns.name), MacDiscoverText.height(of: value, in: columns.value))
    }

    override func layout() {
        super.layout()
        let isReversed = userInterfaceLayoutDirection == .rightToLeft
        let columns = columns(bounds.width)
        name.place(x: isReversed ? bounds.width - columns.name : 0, y: 0, width: columns.name, height: MacDiscoverText.height(of: name, in: columns.name))
        value.place(x: isReversed ? 0 : bounds.width - columns.value, y: 0, width: columns.value, height: MacDiscoverText.height(of: value, in: columns.value))
    }

    override func stateDidChange() {
        guard onClick != nil else { return }
        name.textColor = .white.withAlphaComponent(isPressed ? 0.6 : isHovered ? 1 : 0.94)
        value.textColor = .white.withAlphaComponent(isHovered ? 0.86 : 0.66)
    }
}

/// The album's story in its article's words, folded on a page it shares.
final class MacDiscoverStoryPart: MacDiscoverPart {

    private let opening = MacDiscoverText.label(15, .regular, .white.withAlphaComponent(0.88), lines: 0)
    private let source = MacHomeLinkButton(title: "", symbol: "arrow.up.forward", color: .white)
    private var parts: [NSTextField] = []
    private var shown: [Discover.StoryPart] = []
    private var links: [Bool: MacHomeLinkButton] = [:]
    private var isOpen = false
    private var url: URL?

    init() {
        super.init(.story)
        opening.isSelectable = true
        addSubview(opening)
        addSubview(source)
        source.onClick = { [weak self] in self?.url.map { _ = NSWorkspace.shared.open($0) } }
        for (key, words) in [(true, String(localized: "Show Less")), (false, String(localized: "Read More"))] {
            let link = MacHomeLinkButton(title: words, color: .white)
            link.onClick = { [weak self] in
                self?.isOpen.toggle()
                self?.onResize?()
            }
            link.isHidden = true
            addSubview(link)
            links[key] = link
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func show(_ model: DiscoverAlbumModel) {
        super.show(model)
        guard let story = model.story, !story.text.isEmpty else { return isHidden = true }
        isHidden = false
        opening.stringValue = story.text
        url = model.onward?.url
        source.title = model.onward?.title ?? ""
        source.isHidden = url == nil
        let fresh = model.details?.story ?? []
        guard fresh != shown else { return }
        shown = fresh
        parts.forEach { $0.removeFromSuperview() }
        parts = fresh.flatMap { part in
            let (name, text) = (MacDiscoverText.label(15, .bold, .white, lines: 0), MacDiscoverText.label(14, .regular, .white.withAlphaComponent(0.76), lines: 0))
            name.stringValue = DiscoverCopy.part(part.kind)
            text.stringValue = part.text
            text.isSelectable = true
            return [name, text]
        }
        parts.forEach(addSubview)
    }

    override func arrange(in width: CGFloat) -> CGFloat {
        let canFold = !isRoomy && (!shown.isEmpty || opening.stringValue.count >= 260)
        let isWhole = !canFold || isOpen
        opening.maximumNumberOfLines = isWhole ? 0 : 6
        var y = layHeading(in: width)
        let text = min(width, 760)
        let height = MacDiscoverText.height(of: opening, in: text)
        put(opening, 0, y, CGSize(width: text, height: height), in: width)
        y += height + 14
        for (place, label) in parts.enumerated() {
            label.isHidden = !isWhole
            guard isWhole else { continue }
            let height = MacDiscoverText.height(of: label, in: text)
            put(label, 0, y, CGSize(width: text, height: height), in: width)
            y += height + (place % 2 == 0 ? 5 : 16)
        }
        var x: CGFloat = 0
        for (key, link) in links { link.isHidden = !canFold || key != isOpen }
        if canFold, let link = links[isOpen] {
            put(link, 0, y, link.fittingSize, in: width)
            x = link.fittingSize.width + 20
        }
        guard canFold || !source.isHidden else { return y - 14 }
        if !source.isHidden { put(source, x, y, source.fittingSize, in: width) }
        return y + source.fittingSize.height
    }
}

/// Other albums on an album's page: those by its artist, or those heard with it. They stand on a shelf, and in a grid where
/// the biggest displays give them a column of their own.
final class MacDiscoverOthersPart: MacDiscoverPart {

    /// Tab stops at its albums, which are a group of their own.
    override var acceptsFirstResponder: Bool { false }

    private static let cover: CGFloat = 156
    private let shelf = MacDiscoverShelfView()
    private let grid = MacDiscoverTiledView()
    private let read: (DiscoverAlbumModel) -> (albums: [Int], wall: DiscoverWall?)
    /// How tall a grid of them may be, 0 where they stand on a shelf.
    var tall: CGFloat = 0

    init(_ section: Discover.Section, read: @escaping (DiscoverAlbumModel) -> (albums: [Int], wall: DiscoverWall?)) {
        self.read = read
        super.init(section)
        heading.isHidden = true
        for view in [shelf, grid] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    weak var delegate: MacDiscoverShelfDelegate? {
        didSet { (shelf.delegate, grid.delegate) = (delegate, delegate) }
    }

    override func show(_ model: DiscoverAlbumModel) {
        super.show(model)
        let found = read(model)
        guard let world = model.world, !found.albums.isEmpty else { return isHidden = true }
        isHidden = false
        let (title, subtitle) = (heading.stringValue, DiscoverCopy.albums(found.albums.count))
        let cards = found.albums.prefix(Discover.Page.onShelf).map { Discover.Card(album: $0) }
        shelf.show(MacDiscoverShelfView.Content(
            title: title, subtitle: subtitle, cards: cards, doors: [], kind: nil, wall: found.wall,
            world: world, person: model.person, day: model.day, fit: MacDiscoverShelfView.Fit(cover: Self.cover, sides: (bleed, bleed))
        ))
        grid.show(MacDiscoverTiledView.Content(title: title, subtitle: subtitle, cards: cards, wall: found.wall, world: world, person: model.person, day: model.day))
    }

    func followPreview() {
        shelf.followPreview()
        grid.followPreview()
    }

    override func arrange(in width: CGFloat) -> CGFloat {
        (shelf.isHidden, grid.isHidden) = (tall > 0, tall == 0)
        if tall > 0 {
            let height = grid.arrange(in: width, tall: tall)
            grid.frame = NSRect(x: 0, y: 0, width: width, height: height)
            return height
        }
        let height = MacDiscoverShelfView.height(cover: Self.cover, holdsDoors: false)
        shelf.frame = NSRect(x: -bleed, y: 0, width: width + 2 * bleed, height: height)
        return height - 18
    }
}
