import AppKit
import FlaccyCore

/// The name of a shelf, or of a grid of albums, over what it means, with the way to all of it.
final class MacDiscoverTitledView: NSView {

    private static let titleHeight = MacDiscoverText.height(.systemFont(ofSize: 20, weight: .bold))
    private static let subtitleHeight = MacDiscoverText.height(.systemFont(ofSize: 12))
    static let height = titleHeight + 1 + subtitleHeight

    private let titleLabel = MacDiscoverText.label(20, .bold)
    private let subtitleLabel = MacDiscoverText.label(12, .regular, .secondaryLabelColor)
    private let seeAll = MacHomeLinkButton(title: DiscoverCopy.seeAll)

    init() {
        super.init(frame: .zero)
        titleLabel.setAccessibilityRole(.staticText)
        for view in [titleLabel, subtitleLabel, seeAll] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    /// `onSeeAll` is `nil` where all of it is there already.
    func show(title: String, subtitle: String, onSeeAll: (() -> Void)?) {
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle
        seeAll.isHidden = onSeeAll == nil
        seeAll.setAccessibilityLabel("\(DiscoverCopy.seeAll), \(title)")
        seeAll.onClick = onSeeAll
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let isReversed = userInterfaceLayoutDirection == .rightToLeft
        let link = seeAll.isHidden ? .zero : seeAll.fittingSize
        let words = bounds.width - link.width - 12
        let x = isReversed ? bounds.width - words : 0
        titleLabel.place(x: x, y: 0, width: words, height: Self.titleHeight)
        subtitleLabel.place(x: x, y: Self.titleHeight + 1, width: words, height: Self.subtitleHeight)
        seeAll.frame = NSRect(x: isReversed ? 0 : bounds.width - link.width, y: Self.titleHeight - link.height + 1, width: link.width, height: link.height)
    }
}

/// Albums under a name, in as many columns as they have room for.
final class MacDiscoverTiledView: NSView {

    struct Content {
        let title: String
        let subtitle: String
        let cards: [Discover.Card]
        /// Where the way to all of them leads.
        let wall: DiscoverWall?
        let world: Discover.World
        let person: Discover.Person
        let day: Discover.Day
    }

    private static let gap: CGFloat = 12
    private static let lineGap: CGFloat = 22

    private let title = MacDiscoverTitledView()
    private lazy var tiles = MacDiscoverTiles(make: { MacDiscoverCardView() }, fill: { [weak self] in self?.fill($0, $1) })
    private var content: Content?
    weak var delegate: MacDiscoverShelfDelegate?

    init() {
        super.init(frame: .zero)
        for view in [title, tiles] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    func show(_ content: Content) {
        self.content = content
        title.show(title: content.title, subtitle: content.subtitle, onSeeAll: content.wall.map { wall in { [weak self] in self?.delegate?.open(wall) } })
        tiles.setAccessibilityLabel(content.title)
        tiles.expire()
    }

    /// Puts as many lines of albums as fit in `tall` into `width`, two at least, and answers how tall they are.
    func arrange(in width: CGFloat, tall: CGFloat) -> CGFloat {
        let grid = Discover.Grid(within: width)
        let tile = CGSize(width: grid.cover, height: MacDiscoverCardView.height(side: grid.cover))
        let top = MacDiscoverTitledView.height + Self.gap
        let lines = max(Int(((tall - top) / (tile.height + Self.lineGap)).rounded()), 2)
        title.frame = NSRect(x: 0, y: 0, width: width, height: MacDiscoverTitledView.height)
        tiles.setFrameSize(NSSize(width: width, height: tiles.frame.height))
        tiles.setFrameOrigin(NSPoint(x: 0, y: top))
        tiles.show(min(content?.cards.count ?? 0, lines * grid.columns), MacDiscoverTiles.Plan(
            columns: grid.columns, tile: tile, gap: grid.gap, lineGap: Self.lineGap, sides: (0, 0), ends: (0, 0)
        ))
        let size = tiles.size(in: width)
        tiles.setFrameSize(size)
        return top + size.height
    }

    /// Shows again what a preview that began or ended changed.
    func followPreview() { tiles.refresh() }

    private func fill(_ tile: MacDiscoverTile, _ index: Int) {
        guard let content, let view = tile as? MacDiscoverCardView, content.cards.indices.contains(index) else { return }
        view.show(content.cards[index], on: nil, in: content.world, content.person, content.day, for: delegate)
    }
}

extension MacDiscoverCardView {

    /// Shows an album of the catalogue and passes on to `delegate` what is asked of it.
    func show(_ card: Discover.Card, on kind: Discover.ShelfKind?, in world: Discover.World, _ person: Discover.Person, _ day: Discover.Day, for delegate: MacDiscoverShelfDelegate?) {
        show(DiscoverCardLook(card, on: kind, in: world, person, day))
        isHeard = delegate?.isHeard(card.album) == true
        onClick = { [weak delegate] in delegate?.open(card.album) }
        onCorner = { [weak delegate] in delegate?.pressCorner(of: card.album) }
        onHear = { [weak delegate] in delegate?.hear(card.album) }
        menuProvider = { [weak self, weak delegate] in self.flatMap { delegate?.menu(for: card.album, from: $0) } }
    }
}
