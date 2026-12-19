import Foundation

/// The two places Behind the Song comes to rest: the player with the cards out of sight, or the first card just under
/// the pinned bar.
nonisolated enum BehindTheSongRest: Equatable {
    case player
    case notes
}

/// What happens to the notes when a drag over them lets go.
nonisolated enum BehindTheSongLanding: Equatable {
    /// Past the first card the scroll keeps the momentum the drag gave it.
    case free
    /// A fling back toward the top of the cards keeps its momentum until it gets there and lands on it, so it never carries on
    /// into the player.
    case stopAtNotes
    /// A spring carries the drag's speed to one of the rests.
    case spring(BehindTheSongRest)

    /// The speed, in points per millisecond, past which a drag released inside the first screen goes where it was
    /// heading wherever it let go.
    static let flick: Double = 0.3

    /// Where a drag let go at `offset` comes to rest, given its `velocity` (points per millisecond, positive while the
    /// cards rise), where the scroll's own deceleration would stop it (`proposed`), and the `travel` from the player to
    /// the first card. Inside the first screen the notes either cover the player or leave it, never hang half over it.
    static func after(offset: Double, velocity: Double, proposed: Double, travel: Double) -> BehindTheSongLanding {
        if offset <= 0 { return .free }
        if offset >= travel - 0.5 {
            return velocity < 0 && proposed < travel - 0.5 ? .stopAtNotes : .free
        }
        if velocity > flick { return .spring(.notes) }
        if velocity < -flick { return .spring(.player) }
        return proposed > travel / 2 ? .spring(.notes) : .spring(.player)
    }
}

/// A damped spring that takes the notes from where a drag let go to a rest, starting at the drag's own speed so
/// nothing jumps at the hand-over, and settling with a breath of overshoot rather than a stop. The motion is solved in
/// closed form, so it runs the same at 60 and 120 frames a second.
nonisolated struct BehindTheSongSpring: Equatable {

    /// The spring's period in seconds: about how long the move takes to look finished.
    static let response: Double = 0.5
    /// Under 1, so a fast drag lands with a soft give instead of a stop; close to 1, so a slow one does not bounce.
    static let dampingRatio: Double = 0.86

    /// How far the notes start from the rest, in points.
    let displacement: Double
    /// How fast they start moving, in points per second, positive while the cards rise.
    let velocity: Double

    private var naturalFrequency: Double { 2 * .pi / Self.response }
    private var decay: Double { Self.dampingRatio * naturalFrequency }
    private var dampedFrequency: Double { naturalFrequency * (1 - Self.dampingRatio * Self.dampingRatio).squareRoot() }
    private var sineWeight: Double { (velocity + decay * displacement) / dampedFrequency }

    /// How far from the rest the notes are `time` seconds in.
    func displacement(at time: Double) -> Double {
        let phase = dampedFrequency * time
        return exp(-decay * time) * (displacement * cos(phase) + sineWeight * sin(phase))
    }

    /// How fast the notes move `time` seconds in, in points per second.
    func velocity(at time: Double) -> Double {
        let phase = dampedFrequency * time
        let cosine = sineWeight * dampedFrequency - decay * displacement
        let sine = displacement * dampedFrequency + decay * sineWeight
        return exp(-decay * time) * (cosine * cos(phase) - sine * sin(phase))
    }

    /// Whether the notes are close enough to the rest, and slow enough, that putting them on it cannot be seen.
    func isSettled(at time: Double) -> Bool {
        abs(displacement(at: time)) < 0.25 && abs(velocity(at: time)) < 6
    }
}
