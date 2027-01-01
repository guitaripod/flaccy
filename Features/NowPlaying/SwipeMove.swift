import MidgarCore
import UIKit

/// One move between two places in the player that a finger can carry and let go of: it follows the finger's own travel,
/// finishes or falls back at the speed it was let go at, and always lands, once. `look` draws the move at a point of
/// it, 0 where it began and 1 where it goes, a little past either end under a finger.
@MainActor
final class SwipeMove {

    let distance: CGFloat
    private(set) var byFinger: Bool
    private(set) var progress: CGFloat = 0
    private(set) var isHeld: Bool
    private(set) var isOver = false
    private var grasped: CGFloat = 0
    private var glides = 0
    private var lastMoved = CACurrentMediaTime()
    private let duration: TimeInterval
    private let look: (CGFloat) -> Void
    private let landed: (Bool) -> Void

    init(
        distance: CGFloat, byFinger: Bool, duration: TimeInterval = 0.42,
        look: @escaping (CGFloat) -> Void, landed: @escaping (Bool) -> Void
    ) {
        self.distance = max(distance, 1)
        self.byFinger = byFinger
        self.duration = duration
        self.look = look
        self.landed = landed
        isHeld = byFinger
        look(0)
    }

    /// Draws the move under a finger that has travelled `points` toward where it goes since it took hold.
    func follow(_ points: CGFloat) {
        guard isHeld else { return }
        let next = grasped + points / distance
        if next != progress { lastMoved = CACurrentMediaTime() }
        progress = next
        look(next)
    }

    /// Takes hold of a gliding move where it is now, `shown` of the way along.
    func grasp(at shown: CGFloat) {
        glides += 1
        isHeld = true
        byFinger = true
        grasped = shown
        progress = shown
        lastMoved = CACurrentMediaTime()
        look(shown)
    }

    /// Lets go, `velocity` the finger's speed in points per second toward where the move goes.
    func release(velocity: CGFloat) {
        guard isHeld else { return }
        let come = Double(min(max(progress, 0), 1))
        let speed = BehindTheSongSwipe.releaseVelocity(Double(velocity), restedFor: CACurrentMediaTime() - lastMoved)
        let finishes = BehindTheSongSwipe.finishes(progress: come, velocity: speed)
        let spring = BehindTheSongSwipe.springVelocity(progress: come, velocity: speed, distance: Double(distance), finishes: finishes)
        glide(
            finishes: finishes, springVelocity: CGFloat(spring),
            factor: BehindTheSongSwipe.durationFactor(progress: come, finishes: finishes)
        )
    }

    /// Carries the move to its end, or back where it began, from wherever it is, and sets off `wait` seconds from now.
    func glide(finishes: Bool, springVelocity: CGFloat = 0, factor: Double = 1, after wait: TimeInterval = 0) {
        guard !isOver else { return }
        isHeld = false
        glides += 1
        let glide = glides
        let target: CGFloat = finishes ? 1 : 0
        progress = target
        UIView.animate(
            springDuration: duration * factor, bounce: 0, initialSpringVelocity: springVelocity,
            delay: wait, options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            self.look(target)
        } completion: { [weak self] _ in
            self?.land(glide)
        }
        let latest = MidgarFilmPace.stretched(wait + duration * factor + 0.3)
        DispatchQueue.main.asyncAfter(deadline: .now() + latest) { [weak self] in self?.land(glide) }
    }

    /// Ends the move where it was headed without another frame, for something that changes the player under it.
    func landAtOnce() {
        guard !isOver else { return }
        isHeld = false
        glides += 1
        progress = progress >= 0.5 ? 1 : 0
        look(progress)
        land(glides)
    }

    /// Lands once, and only the glide that was last sent off: one a finger caught again, or that turned round, is
    /// still under way whatever its own animation reports.
    private func land(_ glide: Int) {
        guard glide == glides, !isHeld, !isOver else { return }
        isOver = true
        landed(progress == 1)
    }
}
