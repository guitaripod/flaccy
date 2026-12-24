import AppKit
import FlaccyCore

/// What a shelf, a list or a wall asks of the page it stands on.
protocol MacDiscoverShelfDelegate: AnyObject {
    func open(_ album: Int)
    func open(_ wall: DiscoverWall)
    func pressCorner(of album: Int)
    func hear(_ album: Int)
    func isHeard(_ album: Int) -> Bool
    /// The menu of an album, whose popovers point at `source`.
    func menu(for album: Int, from source: NSView) -> NSMenu?
}

/// A shelf of Discover's on the Mac: its name over what it means, and its albums in a row that scrolls sideways by the
/// wheel, by the keys, and by the arrows that come with the pointer.
final class MacDiscoverShelfView: NSView {

    struct Content {
        let title: String
        let subtitle: String
        let cards: [Discover.Card]
        let doors: [Discover.Door]
        let kind: Discover.ShelfKind?
        /// Where the way to all of it leads.
        let wall: DiscoverWall?
        let world: Discover.World
        let person: Discover.Person
        let day: Discover.Day
        var fit: Fit
    }

    /// How large the covers are, what is between two of them, and what the row leaves free before its first album and after
    /// its last, which it scrolls through.
    struct Fit {
        var cover: CGFloat
        var gap = MacDiscoverShelfView.gap
        var sides: (leading: CGFloat, trailing: CGFloat)
    }

    /// The least there is between two covers.
    static let gap: CGFloat = 18
    private static let headerHeight = MacDiscoverTitledView.height + 8
    private static let ends: (top: CGFloat, bottom: CGFloat) = (6, 18)
    private static let arrowSide: CGFloat = 36

    private let title = MacDiscoverTitledView()
    private let scroll = MacHomeShelfScrollView()
    /// Made when the pointer first comes: glass is a dozen views and a drawing engine of its own, thirty times over on a page.
    private var arrows: (back: MacHomeCircleButton, on: MacHomeCircleButton)?
    private lazy var tiles = MacDiscoverTiles(make: { [weak self] in self?.make() ?? MacDiscoverTile() }, fill: { [weak self] in self?.fill($0, $1) })
    private var content: Content?
    private var holdsDoors = false
    private var hasPointer = false
    private var isPlaced = false

    weak var delegate: MacDiscoverShelfDelegate?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        scroll.documentView = tiles
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.horizontalScrollElasticity = .allowed
        scroll.verticalScrollElasticity = .none
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsetsZero
        for view in [title, scroll] { addSubview(view) }
        tiles.scene = self
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    static func height(cover: CGFloat, holdsDoors: Bool) -> CGFloat {
        headerHeight + ends.top + (holdsDoors ? MacDiscoverDoorView.height(side: cover) : MacDiscoverCardView.height(side: cover)) + ends.bottom
    }

    private var isReversed: Bool { userInterfaceLayoutDirection == .rightToLeft }

    override func layout() {
        super.layout()
        guard let content else { return }
        let (leading, trailing) = content.fit.sides
        title.frame = NSRect(x: isReversed ? trailing : leading, y: 0, width: bounds.width - leading - trailing, height: MacDiscoverTitledView.height)
        scroll.frame = NSRect(x: 0, y: Self.headerHeight, width: bounds.width, height: bounds.height - Self.headerHeight)
        let offset = isPlaced ? distance : 0
        tiles.setFrameSize(tiles.size(in: scroll.contentView.bounds.width))
        scrollTo(offset)
        isPlaced = true
        placeArrows()
        showArrows()
    }

    private func makeArrows() {
        func arrow(_ symbol: String, _ label: String, by direction: CGFloat) -> MacHomeCircleButton {
            let arrow = MacHomeCircleButton(symbol: symbol, label: label, style: .glass, diameter: Self.arrowSide, pointSize: 14)
            arrow.translatesAutoresizingMaskIntoConstraints = true
            arrow.alphaValue = 0
            arrow.setAccessibilityElement(false)
            arrow.onClick = { [weak self] in self?.page(by: direction) }
            addSubview(arrow)
            return arrow
        }
        arrows = (arrow("chevron.backward", String(localized: "Previous"), by: -1), arrow("chevron.forward", String(localized: "Next"), by: 1))
        placeArrows()
    }

    private func placeArrows() {
        guard let arrows, let content else { return }
        let y = Self.headerHeight + Self.ends.top + (content.fit.cover - Self.arrowSide) / 2
        let sides = content.fit.sides
        let edges = [max(sides.leading - Self.arrowSide / 2, 4), bounds.width - max(sides.trailing - Self.arrowSide / 2, 4) - Self.arrowSide]
        arrows.back.frame = NSRect(x: isReversed ? edges[1] : edges[0], y: y, width: Self.arrowSide, height: Self.arrowSide)
        arrows.on.frame = NSRect(x: isReversed ? edges[0] : edges[1], y: y, width: Self.arrowSide, height: Self.arrowSide)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { pointerCame() }

    private func pointerCame() {
        hasPointer = true
        if arrows == nil { makeArrows() }
        showArrows()
    }

    #if DEBUG
    func demoHover() { pointerCame() }
    #endif

    override func mouseExited(with event: NSEvent) {
        hasPointer = false
        showArrows()
    }

    @objc private func moved() { showArrows() }

    /// How far the row has been scrolled from where it starts.
    private var distance: CGFloat {
        let clip = scroll.contentView.bounds
        return isReversed ? tiles.frame.width - clip.maxX : clip.minX
    }

    private var farthest: CGFloat { max(tiles.frame.width - scroll.contentView.bounds.width, 0) }

    private func origin(at distance: CGFloat) -> NSPoint {
        let distance = min(max(distance, 0), farthest)
        return NSPoint(x: isReversed ? tiles.frame.width - scroll.contentView.bounds.width - distance : distance, y: 0)
    }

    private func scrollTo(_ distance: CGFloat) {
        scroll.contentView.scroll(to: origin(at: distance))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func showArrows() {
        guard let arrows else { return }
        arrows.back.isHidden = distance < 2
        arrows.on.isHidden = distance > farthest - 2
        let strength: CGFloat = hasPointer ? 1 : 0
        guard arrows.back.alphaValue != strength else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            arrows.back.animator().alphaValue = strength
            arrows.on.animator().alphaValue = strength
        }
    }

    /// Moves on by as many albums as are in sight, to where one begins.
    private func page(by direction: CGFloat) {
        guard let fit = content?.fit else { return }
        let step = fit.cover + fit.gap
        let room = scroll.contentView.bounds.width - fit.sides.leading - fit.sides.trailing
        let whole = max((room / step).rounded(.down), 1) * step
        let target = origin(at: ((distance + direction * whole) / step).rounded() * step)
        tiles.destination = NSRect(origin: target, size: scroll.contentView.bounds.size)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.38
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            scroll.contentView.animator().setBoundsOrigin(target)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.scroll.reflectScrolledClipView(self.scroll.contentView)
                self.tiles.destination = nil
                self.showArrows()
            }
        }
    }

    func show(_ content: Content) {
        let isAnother = self.content.map { $0.kind != content.kind || $0.title != content.title } ?? true
        self.content = content
        let holdsDoors = !content.doors.isEmpty
        if holdsDoors != self.holdsDoors { tiles.show(0, MacDiscoverTiles.Plan()) }
        self.holdsDoors = holdsDoors
        title.show(title: content.title, subtitle: content.subtitle, onSeeAll: content.wall.map { wall in { [weak self] in self?.delegate?.open(wall) } })
        if isAnother { isPlaced = false }
        tiles.setAccessibilityLabel(content.title)
        tiles.expire()
        fit(content.fit)
    }

    /// Gives the same albums another size and other room, for a window whose own is changing.
    func fit(_ fit: Fit) {
        guard var content else { return }
        content.fit = fit
        self.content = content
        let height = holdsDoors ? MacDiscoverDoorView.height(side: fit.cover) : MacDiscoverCardView.height(side: fit.cover)
        tiles.show(holdsDoors ? content.doors.count : content.cards.count, MacDiscoverTiles.Plan(
            columns: 0, tile: CGSize(width: fit.cover, height: height), gap: fit.gap, lineGap: 0, sides: fit.sides, ends: Self.ends
        ))
        needsLayout = true
    }

    /// Shows again what a preview that began or ended changed.
    func followPreview() { tiles.refresh() }

    private func make() -> MacDiscoverTile {
        holdsDoors ? MacDiscoverDoorView() : MacDiscoverCardView()
    }

    private func fill(_ tile: MacDiscoverTile, _ index: Int) {
        guard let content else { return }
        if let door = tile as? MacDiscoverDoorView, content.doors.indices.contains(index) {
            let leads = content.doors[index]
            door.show(leads, in: content.world)
            door.onClick = { [weak self] in self?.delegate?.open(DiscoverWall(leads)) }
        } else if let view = tile as? MacDiscoverCardView, content.cards.indices.contains(index) {
            view.show(content.cards[index], on: content.kind, in: content.world, content.person, content.day, for: delegate)
        }
    }
}
