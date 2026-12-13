import AppKit

/// Keeps one tile hovered at a time. A quick sweep over a grid can lose a
/// mouse-exited event, which would leave earlier tiles lifted; entering a new
/// tile always un-hovers the previous one.
@MainActor
enum HoverCoordinator {

    private static weak var current: NSView?
    private static var clear: ((Bool) -> Void)?

    static func enter(_ view: NSView, apply: @escaping (Bool) -> Void) {
        if current !== view { clear?(false) }
        current = view
        clear = apply
        apply(true)
    }

    static func exit(_ view: NSView) {
        guard current === view else { return }
        clear?(false)
        current = nil
        clear = nil
    }
}
