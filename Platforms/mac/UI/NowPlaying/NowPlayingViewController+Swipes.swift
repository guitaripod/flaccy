import AppKit
import MidgarCore

/// A two-finger swipe over the player, from the moment its way is clear until it is let go.
struct StageSwipe {

    enum Hold {
        /// Not yet far enough to tell a swipe from a scroll.
        case undecided
        /// A scroll, or anything else that belongs to what lies under the pointer.
        case notOurs
        /// Over an open panel, which goes out by its own side.
        case panel(NowPlayingViewController.Panel)
        /// Over the cover, which brings the next song or the one before.
        case song
        /// Let go, while the trackpad still sends what is left of its speed.
        case spent
    }

    var hold = Hold.undecided
    var travel = CGPoint.zero
    var speed: CGFloat = 0
    var moved: TimeInterval = 0
}

/// Two fingers sideways on the trackpad: over the cover they change the song, over a panel they push it off the stage.
/// The cover and the panels follow the fingers exactly.
extension NowPlayingViewController {

    private static let decisionTravel: CGFloat = 7

    /// Takes one scroll event and says whether it was a swipe's, which nothing under the pointer may see.
    func stageSwiped(_ event: NSEvent) -> Bool {
        guard event.hasPreciseScrollingDeltas else { return false }
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) { swipe = StageSwipe() }
        guard var current = swipe else { return false }
        if !event.momentumPhase.isEmpty {
            guard case .spent = current.hold else { return false }
            if event.momentumPhase.contains(.ended) { swipe = nil }
            return true
        }
        current.travel.x += event.scrollingDeltaX
        current.travel.y += event.scrollingDeltaY
        if event.phase.contains(.changed) {
            let passed = event.timestamp - current.moved
            if current.moved > 0, passed > 0 {
                current.speed = current.speed * 0.4 + event.scrollingDeltaX / CGFloat(passed) * 0.6
            }
            current.moved = event.timestamp
        }
        if case .undecided = current.hold, hypot(current.travel.x, current.travel.y) >= Self.decisionTravel {
            let isSideways = abs(current.travel.x) > abs(current.travel.y) * 1.3
            current.hold = isSideways ? swipeTarget(at: event.locationInWindow) : .notOurs
        }
        swipe = current
        let isOver = event.phase.contains(.ended) || event.phase.contains(.cancelled)
        switch current.hold {
        case .undecided, .notOurs:
            if isOver { swipe = nil }
            return false
        case .panel(let panel):
            if isOver { releasePanel(panel, current, at: event) } else { carry(panel, by: current.travel.x) }
        case .song:
            if isOver { releaseSong(current, at: event) } else { carrySong(by: current.travel.x) }
        case .spent:
            break
        }
        if isOver { swipe?.hold = .spent }
        return !isOver
    }

    private func swipeTarget(at location: NSPoint) -> StageSwipe.Hold {
        let point = stage.convert(location, from: nil)
        guard stage.leaving == nil, chromeRests || !dockView.frame.contains(view.convert(location, from: nil)) else { return .notOurs }
        for panel in [Panel.lyrics, .notes, .queue] where isOpen(panel) && column(of: panel).frame.contains(point) {
            return .panel(panel)
        }
        return stage.parts.cover.frame.contains(point) && player.currentTrack != nil ? .song : .notOurs
    }

    private func outwardSign(of panel: Panel) -> CGFloat {
        stage.isLeading(column(of: panel)) == (stage.userInterfaceLayoutDirection == .leftToRight) ? -1 : 1
    }

    private func carry(_ panel: Panel, by travel: CGFloat) {
        let column = column(of: panel), sign = outwardSign(of: panel)
        let out = travel * sign
        let shown = out >= 0 ? out : -CGFloat(BehindTheSongSwipe.stretch(Double(-out), limit: 44))
        pose(column.layer, x: shown * sign, opacity: 1 - 0.7 * min(max(shown / max(column.bounds.width, 1), 0), 1))
    }

    private func releasePanel(_ panel: Panel, _ swipe: StageSwipe, at event: NSEvent) {
        let column = column(of: panel), sign = outwardSign(of: panel)
        let out = swipe.travel.x * sign
        let speed = BehindTheSongSwipe.releaseVelocity(Double(swipe.speed * sign), restedFor: event.timestamp - swipe.moved)
        let share = Double(out / max(column.bounds.width, 1))
        guard event.phase.contains(.ended), out > 24, BehindTheSongSwipe.finishes(progress: share * 1.6, velocity: speed) else {
            letBack(column.layer)
            return
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        setPanel(panel, open: false, pulled: max(out, 0))
    }

    private func carrySong(by travel: CGFloat) {
        pose(coverContent.layer, x: travel, opacity: 1 - 0.75 * min(abs(travel) / songTravel, 1))
    }

    private var songTravel: CGFloat { max(stage.parts.cover.bounds.width * 0.8, 200) }

    private func releaseSong(_ swipe: StageSwipe, at event: NSEvent) {
        let sign: CGFloat = swipe.travel.x < 0 ? -1 : 1
        let speed = BehindTheSongSwipe.releaseVelocity(Double(swipe.speed * sign), restedFor: event.timestamp - swipe.moved)
        guard let layer = coverContent.layer, event.phase.contains(.ended),
              BehindTheSongSwipe.finishes(progress: Double(abs(swipe.travel.x) / songTravel) * 1.6, velocity: speed) else {
            letBack(coverContent.layer)
            return
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        guard !PlayerMotion.isReduced else {
            pose(layer, x: 0, opacity: 1)
            changeSong(forward: sign < 0)
            return
        }
        let from = swipe.travel.x, shown = layer.opacity
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.changeSong(forward: sign < 0)
                self.pose(layer, x: 0, opacity: 1)
                PlayerMotion.fade(layer, from: 0, to: 1, duration: 0.3)
                PlayerMotion.settle(layer, "transform.translation.x", from: -sign * self.songTravel * 0.6, to: 0)
            }
        }
        let end = sign * max(songTravel, abs(from) + 60)
        pose(layer, x: end, opacity: 0)
        PlayerMotion.fade(layer, from: shown, to: 0, duration: 0.14)
        PlayerMotion.slide(layer, "transform.translation.x", from: from, to: end, duration: 0.14, timing: .easeOut)
        CATransaction.commit()
    }

    private func changeSong(forward: Bool) {
        forward ? nextTrack() : previousTrack()
    }

    private func pose(_ layer: CALayer?, x: CGFloat, opacity: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.setAffineTransform(CGAffineTransform(translationX: x, y: 0))
        layer?.opacity = Float(opacity)
        CATransaction.commit()
    }

    private func letBack(_ layer: CALayer?) {
        guard let layer else { return }
        let x = layer.affineTransform().tx, opacity = layer.opacity
        pose(layer, x: 0, opacity: 1)
        PlayerMotion.fade(layer, from: opacity, to: 1, duration: 0.25)
        PlayerMotion.settle(layer, "transform.translation.x", from: x, to: 0)
    }
}
