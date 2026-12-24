import AppKit
import FlaccyCore

extension KeyWalk.Step {

    /// The arrow that was pressed, if it was one.
    init?(_ event: NSEvent) {
        switch event.specialKey {
        case .leftArrow?: self = .left
        case .rightArrow?: self = .right
        case .upArrow?: self = .up
        case .downArrow?: self = .down
        default: return nil
        }
    }
}

/// What an arrow can take the keys to: an album, a button, or a shelf or a wall of them as one.
protocol MacKeyTarget: NSView {
    var takesKeys: Bool { get }
    /// Where it stands in the window, as far as it can be scrolled into sight up and down.
    var windowPlace: NSRect { get }
    /// Takes the keys to what of it is nearest to `place`, which is in the window.
    func takeKeys(near place: NSRect)
}

/// The ground of a page that is walked with the keys. It holds them while nothing on the page does, so Escape still leads
/// back, and an arrow goes from anything on it to the nearest on that side.
final class MacKeysGround: NSView {

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { false }

    override func keyDown(with event: NSEvent) {
        guard KeyWalk.Step(event) == .down else { return super.keyDown(with: event) }
        window?.selectKeyView(following: self)
    }

    /// Takes the keys in a popover that has just come up, so nothing in it wears a ring until a key is pressed.
    func takeKeysOfPopover() {
        window?.autorecalculatesKeyViewLoop = true
        window?.recalculateKeyViewLoop()
        window?.makeFirstResponder(self)
    }

    /// Goes from what has the keys to the nearest on that side, and answers whether anything stands there.
    @discardableResult
    func walk(_ step: KeyWalk.Step, from here: any MacKeyTarget, at place: NSRect) -> Bool {
        let others = Self.targets(on: self).filter { $0 !== here }
        guard let next = KeyWalk.next(step, from: place, among: others.map(\.windowPlace)) else { return false }
        others[next].takeKeys(near: place)
        return true
    }

    /// Everything in sight on a view that the keys can go to, a shelf or a wall as one.
    static func targets(on view: NSView) -> [any MacKeyTarget] {
        view.subviews.flatMap { part -> [any MacKeyTarget] in
            if part.isHidden { return [] }
            if let target = part as? any MacKeyTarget, target.takesKeys { return [target] }
            return targets(on: part)
        }
    }
}

/// Something to press that the keys can come to: Return presses it, and an arrow goes on from it.
class MacKeyedView: MacHomeInteractiveView, MacKeyTarget {

    /// Whether Space presses it too, as it does every button. On an album Space plays and pauses, as in a list of songs.
    var isButton: Bool { true }

    /// What the ring of the keys goes around, and how round its corners are.
    var ring: NSRect { bounds }
    var ringRadius: CGFloat { 6 }

    var takesKeys: Bool { takesPresses && isAccessibilityElement() }
    var windowPlace: NSRect { convert(bounds, to: nil) }

    private var group: MacKeyGroup? { nearest(MacKeyGroup.self) }

    /// A click presses it and leaves the keys where they are.
    override var acceptsFirstResponder: Bool { takesKeys && NSApp.currentEvent?.type != .leftMouseDown }

    /// A group is one stop for Tab, whatever stands on it. A button on its own is a stop where the system is told to stop at
    /// buttons, and an album always.
    override var canBecomeKeyView: Bool {
        super.canBecomeKeyView && group == nil && (!isButton || NSApp.isFullKeyboardAccessEnabled)
    }

    override var focusRingMaskBounds: NSRect { ring }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: ring, xRadius: ringRadius, yRadius: ringRadius).fill()
    }

    func takeKeys(near place: NSRect) { window?.makeFirstResponder(self) }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        group?.keysCame(to: self)
        scrollToVisible(ring.insetBy(dx: -12, dy: -12))
        return true
    }

    override func keyDown(with event: NSEvent) {
        if let step = KeyWalk.Step(event) {
            if group?.walk(step, from: self) != true { nearest(MacKeysGround.self)?.walk(step, from: self, at: windowPlace) }
        } else if event.isReturn || (isButton && event.charactersIgnoringModifiers == " ") {
            activate()
        } else if !event.isBackTab || !giveKeysBack() {
            super.keyDown(with: event)
        }
    }
}

/// A shelf, a wall, a list or a row of buttons. Tab stops at it once, at what on it had the keys last or else at the first
/// there is, and the arrows go on from there.
class MacKeyGroup: NSView {

    private weak var last: MacKeyedView?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { NSApp.currentEvent?.type != .leftMouseDown && !isHidden && first != nil }
    override var canBecomeKeyView: Bool { super.canBecomeKeyView && !holdsKeys }

    /// What Tab comes to when nothing on it had the keys yet: what is read first.
    var first: (any MacKeyTarget)? {
        let side: CGFloat = userInterfaceLayoutDirection == .rightToLeft ? -1 : 1
        return MacKeysGround.targets(on: self).map { ($0, $0.windowPlace) }.min { one, other in
            let lower = (other.1.maxY - one.1.maxY).rounded()
            return lower == 0 ? side * one.1.midX < side * other.1.midX : lower < 0
        }?.0
    }

    private var holdsKeys: Bool { (window?.firstResponder as? NSView)?.isDescendant(of: self) == true }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        DispatchQueue.main.async { [weak self] in
            guard let self, window?.firstResponder === self else { return }
            handOn()
        }
        return true
    }

    /// Hands the keys it was given to something on it.
    func handOn() {
        let last = last.flatMap { $0.takesKeys && !$0.isHiddenOrHasHiddenAncestor && $0.isDescendant(of: self) ? $0 : nil }
        (last ?? first)?.takeKeys(near: windowPlace)
    }

    var windowPlace: NSRect { convert(bounds, to: nil) }

    func keysCame(to view: MacKeyedView) { last = view }

    /// Goes on to another of its own by its own order, and answers whether there was one. Where it has none the arrow goes by
    /// what stands where on the page.
    func walk(_ step: KeyWalk.Step, from view: MacKeyedView) -> Bool { false }
}

extension NSCollectionView {

    /// Selects the first tile in sight where none is selected, and answers whether it did. AppKit's arrows go on from a
    /// selection and do nothing in a grid that Tab has just come to.
    func selectFirstInSight() -> Bool {
        let seen = visibleRect
        let tiles = selectionIndexPaths.isEmpty ? indexPathsForVisibleItems().sorted() : []
        guard let first = tiles.first(where: { item(at: $0).map { seen.contains($0.view.frame) } ?? false }) ?? tiles.first else { return false }
        selectItems(at: [first], scrollPosition: [])
        delegate?.collectionView?(self, didSelectItemsAt: [first])
        return true
    }
}

extension NSEvent {

    /// Whether this is Shift-Tab.
    var isBackTab: Bool { specialKey == .backTab }
}

extension NSView {

    /// Hands the keys to the stop before this one, and answers whether there is one. AppKit's own way back passes over a
    /// group that was filled after the page around it stood, although its chain holds it.
    func giveKeysBack() -> Bool {
        guard let window else { return false }
        window.recalculateKeyViewLoop()
        var passed: Set<ObjectIdentifier> = [ObjectIdentifier(self)]
        var stop = previousKeyView
        while let view = stop, passed.insert(ObjectIdentifier(view)).inserted {
            if view.canBecomeKeyView { return window.makeFirstResponder(view) }
            stop = view.previousKeyView
        }
        return false
    }

    /// The nearest view of a kind that this one stands on.
    func nearest<Kind: NSView>(_ kind: Kind.Type) -> Kind? {
        sequence(first: self, next: \.superview).dropFirst().lazy.compactMap { $0 as? Kind }.first
    }
}
