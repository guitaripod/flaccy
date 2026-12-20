import Foundation

/// How a drag between the cover and Behind the Song ends once the finger lets go, either way. `progress` is how far
/// the drag carried the move, 0 where it started and 1 where it was going; `velocity` is the finger's speed along the
/// move in points per second, positive toward where it was going; `distance` is how far the move travels in points.
nonisolated enum BehindTheSongSwipe {

    /// A release at least this fast, in points per second, goes the way it was heading wherever it lets go.
    static let flick: Double = 260

    /// How long, in seconds, a finger must have rested before it lets go for the release to count as still.
    static let stillAfter: Double = 0.08

    /// The speed a release really had: a pan keeps reporting the speed of the finger's last movement through a pause,
    /// so a finger that rested before letting go let go at no speed at all, and a pan that could not measure the speed
    /// (it reports one that is not a number) counts as still too.
    static func releaseVelocity(_ velocity: Double, restedFor seconds: Double) -> Double {
        guard velocity.isFinite, seconds <= stillAfter else { return 0 }
        return velocity
    }

    /// Whether the move finishes where it was going rather than falling back: a flick goes the way it was heading,
    /// a slower release to whichever side the drag had mostly reached.
    static func finishes(progress: Double, velocity: Double) -> Bool {
        if velocity >= flick { return true }
        if velocity <= -flick { return false }
        return progress >= 0.5
    }

    /// The speed the spring that ends the move starts at, in UIKit's unit for it: the finger's speed over the distance
    /// still to go, so the cover and the notes leave the finger at the speed it let go at. A release heading the other
    /// way starts the spring from rest.
    static func springVelocity(progress: Double, velocity: Double, distance: Double, finishes: Bool) -> Double {
        let remaining = (finishes ? 1 - progress : progress) * distance
        guard remaining > 1 else { return 0 }
        let toward = (finishes ? velocity : -velocity) / remaining
        guard toward.isFinite else { return 0 }
        return min(max(toward, 0), 40)
    }

    /// The share of the spring's usual duration the rest of the move takes: all of it from one end, less as the drag
    /// gets closer, never so little that it snaps.
    static func durationFactor(progress: Double, finishes: Bool) -> Double {
        let remaining = finishes ? 1 - progress : progress
        return min(max(remaining, 0.45), 1)
    }

    /// How much of the cover, the controls, the compact header and the notes shows at a point of the move, each from
    /// 0 to 1, and how far the move has settled toward the notes. `notes` is 0 on the cover and 1 on the notes, and may
    /// run past either end under a finger. The controls step aside first and the cover is nearly gone before the notes
    /// show much, so the two never read through each other; the header comes in last, over where the cover was.
    struct Look: Equatable {
        let cover: Double
        let controls: Double
        let header: Double
        let notes: Double
        let settled: Double
    }

    static func look(notes: Double) -> Look {
        let settled = min(max(notes, 0), 1)
        return Look(
            cover: 1 - ramp(settled, from: 0, to: 0.45),
            controls: 1 - ramp(settled, from: 0, to: 0.35),
            header: ramp(settled, from: 0.55, to: 1),
            notes: ramp(settled, from: 0.2, to: 0.75),
            settled: settled
        )
    }

    /// How far, in points, the cover has lifted and the notes risen at a point of the move: the finger's own travel
    /// between the ends, and a give that grows ever more slowly past them, the way a scroll view's edge stretches.
    static func lift(notes: Double, distance: Double) -> Double {
        if notes < 0 { return -stretch(-notes * distance) }
        if notes > 1 { return distance + stretch((notes - 1) * distance) }
        return notes * distance
    }

    /// How far an edge gives under `overshoot` points of finger travel past it, never more than `limit`.
    static func stretch(_ overshoot: Double, limit: Double = 90) -> Double {
        guard overshoot > 0 else { return 0 }
        return limit * (1 - 1 / (overshoot * 0.55 / limit + 1))
    }

    private static func ramp(_ value: Double, from start: Double, to end: Double) -> Double {
        min(max((value - start) / (end - start), 0), 1)
    }
}
