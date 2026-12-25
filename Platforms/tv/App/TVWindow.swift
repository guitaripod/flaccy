import UIKit

/// The app's window, which sees every press of the remote before any screen does. Play/Pause works everywhere, whatever has the
/// focus, and the press that wakes a resting player does nothing else.
final class TVWindow: UIWindow {

    /// Told about every press and touch. True means the screen was resting and this press only woke it.
    var onActivity: (() -> Bool)?
    var onPlayPause: (() -> Void)?

    private var isSwallowing = false

    override func sendEvent(_ event: UIEvent) {
        guard let presses = event as? UIPressesEvent else {
            if event.type == .touches { _ = onActivity?() }
            super.sendEvent(event)
            return
        }
        if takes(presses) { return }
        super.sendEvent(event)
    }

    /// Whether the presses stop here. A press whose beginning was kept is kept to its end.
    private func takes(_ event: UIPressesEvent) -> Bool {
        let presses = event.allPresses
        let isOver = presses.allSatisfy { $0.phase == .ended || $0.phase == .cancelled }
        if isSwallowing {
            if isOver { isSwallowing = false }
            return true
        }
        guard let begun = presses.first(where: { $0.phase == .began }) else { return false }
        let wokeUp = onActivity?() ?? false
        if begun.type == .playPause {
            onPlayPause?()
            isSwallowing = true
            return true
        }
        isSwallowing = wokeUp
        return wokeUp
    }
}
