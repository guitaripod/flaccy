import CoreGraphics
import Foundation

/// A damped spring solved in closed form, so the player lands on the same curve at 60 Hz, at 120 Hz and through a
/// dropped frame. Positions are the player's progress between the dock (0) and full screen (1).
nonisolated struct MorphSpring: Equatable, Sendable {

    /// The longest step one frame may take: a late frame is made up over the next ones instead of jumping ahead.
    static let longestStep: TimeInterval = 1.0 / 30.0

    let target: CGFloat
    private let displacement: CGFloat
    private let velocity: CGFloat
    private let decay: CGFloat
    private let frequency: CGFloat
    private var elapsed: TimeInterval = 0

    /// `stiffness` and `damping` must leave the spring underdamped, as the player's are.
    init(from position: CGFloat, to target: CGFloat, velocity: CGFloat, stiffness: CGFloat, damping: CGFloat) {
        self.target = target
        self.velocity = velocity
        displacement = position - target
        decay = damping / 2
        frequency = max(stiffness - decay * decay, .ulpOfOne).squareRoot()
    }

    var position: CGFloat { target + offset }

    /// The player stops at either end, so the spring is over the moment it first reaches its target: the overshoot
    /// after that is under a point and never drawn, and waiting it out kept the mini player away for no reason.
    var isSettled: Bool { displacement * offset <= 0 || (abs(offset) < 0.001 && abs(speed) < 0.02) }

    mutating func advance(by step: TimeInterval) {
        elapsed += min(max(step, 0), Self.longestStep)
    }

    private var swing: CGFloat { (velocity + decay * displacement) / frequency }

    private var envelope: CGFloat { exp(-decay * CGFloat(elapsed)) }

    private var offset: CGFloat {
        let angle = frequency * CGFloat(elapsed)
        return envelope * (displacement * cos(angle) + swing * sin(angle))
    }

    private var speed: CGFloat {
        let angle = frequency * CGFloat(elapsed)
        return envelope * (
            (swing * frequency - decay * displacement) * cos(angle)
                - (displacement * frequency + decay * swing) * sin(angle)
        )
    }
}
