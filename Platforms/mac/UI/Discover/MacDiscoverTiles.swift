import AppKit
import FlaccyCore

/// A tile on a shelf or on a wall, or a line of a list: it can be clicked, and reached, walked and opened with the keys.
class MacDiscoverTile: MacHomeInteractiveView {

    enum Step {
        case back
        case on
        case up
        case down
    }

    /// Moves the keys to a tile beside this one.
    var onStep: ((Step) -> Void)?

    /// What the ring of the keys goes around, and how round its corners are.
    var ring: NSRect { bounds }
    var ringRadius: CGFloat { 10 }

    /// Puts a view into the tile, mirrored for a page that is read from the right.
    func put(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
        let x = userInterfaceLayoutDirection == .rightToLeft ? bounds.width - x - width : x
        if let label = view as? NSTextField {
            label.place(x: x, y: y, width: width, height: height)
        } else {
            view.frame = NSRect(x: x, y: y, width: max(width, 0), height: max(height, 0))
        }
    }

    /// Lays a label from `y` down and answers where the next one starts.
    func stack(_ label: NSTextField, at x: CGFloat, _ y: CGFloat, _ width: CGFloat, gap: CGFloat) -> CGFloat {
        let height = MacDiscoverText.height(of: label, in: width)
        put(label, x, y, width, height)
        return height > 0 ? y + height + gap : y
    }

    /// Lets go of what it shows before it is put away.
    func reset() {
        onClick = nil
        menuProvider = nil
        onStep = nil
        setHovered(false)
    }

    /// A click opens a tile and leaves the keys where they are.
    override var acceptsFirstResponder: Bool { NSApp.currentEvent?.type != .leftMouseDown }

    override var focusRingMaskBounds: NSRect { ring }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: ring, xRadius: ringRadius, yRadius: ringRadius).fill()
    }

    override func keyDown(with event: NSEvent) {
        let isReversed = userInterfaceLayoutDirection == .rightToLeft
        switch event.specialKey {
        case .carriageReturn?, .enter?: onClick?()
        case .leftArrow?: onStep?(isReversed ? .on : .back)
        case .rightArrow?: onStep?(isReversed ? .back : .on)
        case .upArrow?: onStep?(.up)
        case .downArrow?: onStep?(.down)
        default: super.keyDown(with: event)
        }
    }

    /// Says the album, and offers what the pointer finds in its corner and over its cover: VoiceOver takes the tile for one
    /// button and passes over the round ones inside it.
    func speak(_ look: DiscoverCardLook, canHear: Bool, corner: @escaping () -> Void, hear: @escaping () -> Void) {
        speak(as: .button, look.words.spoken)
        var offers = [(DiscoverCopy.corner(look.place), corner)]
        if canHear { offers.append((MacDiscoverCornerButton.Job.hear.words, hear)) }
        setAccessibilityCustomActions(offers.map { name, action in
            NSAccessibilityCustomAction(name: name) {
                action()
                return true
            }
        })
    }

    override func accessibilityPerformPress() -> Bool {
        guard onClick != nil else { return false }
        onClick?()
        return true
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard let menu = menuProvider?() else { return false }
        popUp(menu)
        return true
    }
}

/// Tiles of one size on one line or in a grid, of which only those in sight are there, so a wall of every album costs what
/// a screenful does. They stand from the right where the language is read from there.
final class MacDiscoverTiles: NSView {

    struct Plan: Equatable {
        /// How many stand on a line, 0 for one line as long as it takes.
        var columns = 0
        var tile = CGSize.zero
        var gap: CGFloat = 0
        var lineGap: CGFloat = 0
        /// What is left free around them.
        var sides: (leading: CGFloat, trailing: CGFloat) = (0, 0)
        var ends: (top: CGFloat, bottom: CGFloat) = (0, 0)

        static func == (one: Plan, other: Plan) -> Bool {
            one.columns == other.columns && one.tile == other.tile && one.gap == other.gap && one.lineGap == other.lineGap
                && one.sides == other.sides && one.ends == other.ends
        }
    }

    /// How far past the edge tiles are made ready, as a part of what is in sight.
    private static let ahead: CGFloat = 0.25
    private static let mostSpare = 24

    private let make: () -> MacDiscoverTile
    private let fill: (MacDiscoverTile, Int) -> Void
    private(set) var plan = Plan()
    private(set) var count = 0
    private var shown: [Int: MacDiscoverTile] = [:]
    private var spare: [MacDiscoverTile] = []
    private var lit = 0..<0

    /// Where a scroll under way will end, so its tiles are there before it is.
    var destination: NSRect? {
        didSet { update() }
    }

    /// Called when the keys leave upwards or downwards, with where the tile they leave stands.
    var onLeave: ((MacDiscoverTile.Step, NSRect) -> Void)?

    init(make: @escaping () -> MacDiscoverTile, fill: @escaping (MacDiscoverTile, Int) -> Void) {
        self.make = make
        self.fill = fill
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    private var isReversed: Bool { userInterfaceLayoutDirection == .rightToLeft }

    /// How big the tiles are together when they stand in a view `width` wide.
    func size(in width: CGFloat) -> CGSize {
        guard count > 0 else { return CGSize(width: width, height: 0) }
        let lines = plan.columns == 0 ? 1 : (count + plan.columns - 1) / plan.columns
        let height = plan.ends.top + plan.ends.bottom + CGFloat(lines) * plan.tile.height + CGFloat(lines - 1) * plan.lineGap
        guard plan.columns == 0 else { return CGSize(width: width, height: height) }
        let line = plan.sides.leading + plan.sides.trailing + CGFloat(count) * plan.tile.width + CGFloat(count - 1) * plan.gap
        return CGSize(width: max(line, width), height: height)
    }

    func frame(of index: Int) -> NSRect {
        let (line, column) = plan.columns == 0 ? (0, index) : (index / plan.columns, index % plan.columns)
        let x = (plan.sides.leading + CGFloat(column) * (plan.tile.width + plan.gap)).rounded()
        let y = plan.ends.top + CGFloat(line) * (plan.tile.height + plan.lineGap)
        return NSRect(x: isReversed ? bounds.width - x - plan.tile.width : x, y: y, width: plan.tile.width, height: plan.tile.height)
    }

    /// Shows `count` tiles as `plan` has them. What is in sight is filled anew.
    func show(_ count: Int, _ plan: Plan) {
        self.count = count
        self.plan = plan
        for (index, tile) in shown {
            if index < count {
                tile.frame = frame(of: index)
                fill(tile, index)
            } else {
                putAway(tile, at: index)
            }
        }
        lit = 0..<0
        update()
    }

    /// Fills what is in sight again, for a change that moves nothing.
    func refresh() {
        for (index, tile) in shown { fill(tile, index) }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let isWider = newSize.width != frame.width
        super.setFrameSize(newSize)
        if isWider, isReversed { for (index, tile) in shown { tile.frame = frame(of: index) } }
        update()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        guard window != nil else { return }
        var view = superview
        while let current = view {
            if let clip = current as? NSClipView {
                clip.postsBoundsChangedNotifications = true
                clip.postsFrameChangedNotifications = true
                for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
                    NotificationCenter.default.addObserver(self, selector: #selector(sightMoved), name: name, object: clip)
                }
            }
            view = current.superview
        }
        update()
    }

    @objc private func sightMoved() { update() }

    /// What can be seen of this view and a little more, through every view that clips it.
    private var sight: NSRect {
        let now = sightNow
        guard let destination, !now.isEmpty else { return now }
        return now.union(destination)
    }

    private var sightNow: NSRect {
        var sight = bounds
        var view = superview
        while let current = view {
            if let clip = current as? NSClipView {
                let room = clip.bounds.insetBy(dx: -clip.bounds.width * Self.ahead, dy: -clip.bounds.height * Self.ahead)
                sight = sight.intersection(convert(room, from: clip))
                guard !sight.isEmpty else { return .zero }
            }
            view = current.superview
        }
        return sight
    }

    private func indexes(in sight: NSRect) -> Range<Int> {
        guard count > 0, !sight.isEmpty, plan.tile.width > 0, plan.tile.height > 0 else { return 0..<0 }
        func span(_ low: CGFloat, _ high: CGFloat, _ start: CGFloat, _ step: CGFloat, _ size: CGFloat) -> (first: Int, end: Int) {
            (max(Int(((low - start - size) / step).rounded(.up)), 0), max(Int(((high - start) / step).rounded(.up)), 0))
        }
        if plan.columns == 0 {
            let (low, high) = isReversed ? (bounds.width - sight.maxX, bounds.width - sight.minX) : (sight.minX, sight.maxX)
            let found = span(low, high, plan.sides.leading, plan.tile.width + plan.gap, plan.tile.width)
            return min(found.first, count)..<max(min(found.end, count), min(found.first, count))
        }
        let found = span(sight.minY, sight.maxY, plan.ends.top, plan.tile.height + plan.lineGap, plan.tile.height)
        let first = min(found.first * plan.columns, count)
        return first..<max(min(found.end * plan.columns, count), first)
    }

    private func update() {
        let wanted = window == nil ? 0..<0 : indexes(in: sight)
        guard wanted != lit else { return }
        lit = wanted
        for (index, tile) in shown where !wanted.contains(index) { putAway(tile, at: index) }
        for index in wanted where shown[index] == nil {
            let tile = spare.popLast() ?? make()
            if tile.superview !== self { addSubview(tile) }
            tile.isHidden = false
            tile.frame = frame(of: index)
            shown[index] = tile
            fill(tile, index)
            tile.onStep = { [weak self, weak tile] step in tile.map { self?.walk(step, from: $0) } }
        }
    }

    private func putAway(_ tile: MacDiscoverTile, at index: Int) {
        shown[index] = nil
        tile.reset()
        if spare.count < Self.mostSpare, window != nil {
            tile.isHidden = true
            spare.append(tile)
        } else {
            tile.removeFromSuperview()
        }
    }

    private func walk(_ step: MacDiscoverTile.Step, from tile: MacDiscoverTile) {
        guard let index = shown.first(where: { $0.value === tile })?.key else { return }
        let next = switch step {
        case .back: index - 1
        case .on: index + 1
        case .up: plan.columns == 0 ? -1 : index - plan.columns
        case .down: plan.columns == 0 ? -1 : index + plan.columns
        }
        guard (0..<count).contains(next) else {
            if step == .up || step == .down { onLeave?(step, tile.frame) }
            return
        }
        focus(next)
    }

    /// Moves the keys to a tile, bringing it into sight first.
    func focus(_ index: Int) {
        guard (0..<count).contains(index) else { return }
        scrollToVisible(frame(of: index).insetBy(dx: -plan.gap, dy: -max(plan.lineGap, 16)))
        update()
        shown[index].map { _ = window?.makeFirstResponder($0) }
    }

    /// Moves the keys to the tile nearest to where another shelf's was, `x` being in the window.
    func focus(nearest x: CGFloat) {
        let near = convert(NSPoint(x: x, y: 0), from: nil).x
        lit.min { abs(frame(of: $0).midX - near) < abs(frame(of: $1).midX - near) }.map(focus)
    }
}
