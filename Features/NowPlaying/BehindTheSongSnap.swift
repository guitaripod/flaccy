import Foundation

/// The two places Behind the Song comes to rest inside the first screen: the player with the cards out of sight, or
/// the first card just under the pinned bar.
nonisolated enum BehindTheSongRest: Equatable {
    case player
    case notes
}

/// Where a drag over the notes ends up once it lets go, and how it gets there. The scroll view keeps its own momentum
/// and deceleration throughout; a landing only moves the point it decelerates to, the way paging does, so the motion
/// is UIKit's and a finger can take hold of it at any moment.
nonisolated struct BehindTheSongLanding: Equatable {

    /// How the scroll view reaches the target.
    enum Motion: Equatable {
        /// Its own deceleration, retargeted: the release was already heading there.
        case decelerate
        /// An animated move from a standstill: the release was too slow, or heading the other way, to carry it there.
        case glide
    }

    let rest: BehindTheSongRest
    let motion: Motion

    /// The speed, in points per millisecond, past which a drag released inside the first screen goes where it was
    /// heading wherever it let go.
    static let flick: Double = 0.3

    /// Below this speed, in points per millisecond, a release counts as still: deceleration has nothing to carry.
    static let still: Double = 0.05

    /// Where a drag let go at `offset` comes to rest, given its `velocity` (points per millisecond, positive while the
    /// cards rise), where the scroll's own deceleration would stop it (`proposed`) and the `travel` from the player to
    /// the first card; nil leaves the scroll view entirely to itself. The notes never come to rest half over the
    /// player, a swipe from the player stops on the first card instead of flying past it, and a fling back from deep in
    /// the cards decelerates to their top instead of carrying on into the player.
    static func after(offset: Double, velocity: Double, proposed: Double, travel: Double) -> BehindTheSongLanding? {
        if offset <= 0 { return nil }
        if offset >= travel - 0.5, proposed >= travel - 0.5 { return nil }
        if offset > travel + 0.5 { return landing(.notes, from: offset, velocity: velocity, travel: travel) }
        return inside(offset: offset, velocity: velocity, proposed: proposed, travel: travel)
    }

    /// The rule inside the first screen: a flick goes where it was heading, a slower release to the side its own
    /// deceleration would mostly reach.
    private static func inside(offset: Double, velocity: Double, proposed: Double, travel: Double) -> BehindTheSongLanding {
        let rest: BehindTheSongRest
        if velocity > flick {
            rest = .notes
        } else if velocity < -flick {
            rest = .player
        } else {
            rest = proposed > travel / 2 ? .notes : .player
        }
        return landing(rest, from: offset, velocity: velocity, travel: travel)
    }

    private static func landing(_ rest: BehindTheSongRest, from offset: Double, velocity: Double, travel: Double) -> BehindTheSongLanding {
        let target = rest == .notes ? travel : 0
        let heading = (target - offset) * velocity > 0 && abs(velocity) > still
        return BehindTheSongLanding(rest: rest, motion: heading ? .decelerate : .glide)
    }
}
