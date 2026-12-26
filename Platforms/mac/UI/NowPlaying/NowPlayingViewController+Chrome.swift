import AppKit
import MidgarCore

/// The controls of the full-window player leave the window to the words while a song with timed lyrics plays and
/// nobody moves the pointer, and are back with the first movement.
extension NowPlayingViewController {

    static let chromeRestDelay: TimeInterval = 3

    func followPointer() {
        view.addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil
        ))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        wakeChrome()
    }

    /// Hears what the panels and controls would keep to themselves: a key or a click that brings the controls back, and
    /// the two-finger swipes, which begin over whatever lies under the pointer.
    func listenForEvents() {
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] event in
            nonisolated(unsafe) let heard = event
            return MainActor.assumeIsolated { self?.hears(heard) ?? false } ? nil : event
        }
    }

    /// Whether an event of the player's window was a swipe on its stage, which nobody else is to hear.
    private func hears(_ event: NSEvent) -> Bool {
        guard let window = view.window, event.window === window else { return false }
        guard event.type != .scrollWheel else { return stageSwiped(event) }
        wakeChrome()
        return false
    }

    func stopListeningForEvents() {
        eventMonitor.map(NSEvent.removeMonitor)
        eventMonitor = nil
    }

    func wordsChanged() {
        if !lyricsPanel.showsTimedLines { wakeChrome() }
        restChromeSoon()
    }

    func wakeChrome() {
        setChromeResting(false)
        restChromeSoon()
    }

    func restChromeSoon() {
        chromeRest?.cancel()
        chromeRest = nil
        guard chromeMayRest else { return }
        let rest = DispatchWorkItem { [weak self] in
            guard let self, chromeMayRest else { return }
            guard !isPointerOnChrome else {
                restChromeSoon()
                return
            }
            setChromeResting(true)
        }
        chromeRest = rest
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.chromeRestDelay, execute: rest)
    }

    /// The controls stay for anyone who finds their way by them: VoiceOver, the keyboard's focus among them, a popover
    /// or a menu of theirs, a finger on the timeline.
    private var chromeMayRest: Bool {
        lyricsShown && lyricsPanel.showsTimedLines && player.isPlaying && !scrubber.isScrubbing && swipe == nil
            && !NSWorkspace.shared.isVoiceOverEnabled && view.window?.childWindows?.isEmpty != false
            && view.window?.attachedSheet == nil && !hasKeyboardFocusOnChrome
    }

    private var hasKeyboardFocusOnChrome: Bool {
        guard let focused = view.window?.firstResponder as? NSView else { return false }
        return focused.isDescendant(of: headerView) || focused.isDescendant(of: dockView)
    }

    private var isPointerOnChrome: Bool {
        guard let window = view.window, window.isVisible else { return false }
        let pointer = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return headerView.frame.insetBy(dx: 0, dy: -12).contains(pointer) || dockView.frame.contains(pointer)
    }

    private func setChromeResting(_ rests: Bool) {
        guard rests != chromeRests, isViewLoaded else { return }
        chromeRests = rests
        let covered = rests ? 0 : stage.footRoom
        let isAnimated = !PlayerMotion.isReduced
        lyricsPanel.setFoot(rest: stage.footRoom, showing: covered, animated: isAnimated)
        queuePanel.setFoot(rest: stage.footRoom, showing: covered, animated: isAnimated)
        for (part, away) in [(headerView, CGFloat(14)), (dockView, -28)] {
            guard let layer = part?.layer else { continue }
            let now = layer.presentation() ?? layer
            let faded = now.opacity, moved = now.affineTransform().ty
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.opacity = rests ? 0 : 1
            layer.setAffineTransform(rests && isAnimated ? CGAffineTransform(translationX: 0, y: away) : .identity)
            PlayerMotion.fade(layer, from: faded, to: rests ? 0 : 1, duration: rests ? PlayerMotion.chrome : 0.2)
            if isAnimated {
                PlayerMotion.slide(
                    layer, "transform.translation.y", from: moved, to: rests ? away : 0,
                    duration: rests ? PlayerMotion.chrome : 0.28, timing: rests ? .easeInEaseOut : .easeOut)
            }
            CATransaction.commit()
        }
        if rests, view.window?.isKeyWindow == true, NSApp.isActive { NSCursor.setHiddenUntilMouseMoves(true) }
        MidgarLog.debug("Now Playing controls \(rests ? "rest" : "back")", category: .ui)
    }
}
