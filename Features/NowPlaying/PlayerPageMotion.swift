import CoreGraphics

/// How the player gives its lyrics and queue the screen: how far the controls have stepped out of their way, what of
/// the controls shows at each point of that, and the sizes that follow from the room a page has.
nonisolated enum PlayerPageMotion {

    /// The places the controls rest at while lyrics or the queue have the player.
    enum Level: Equatable, CaseIterable {
        /// Every row, as over the cover.
        case full
        /// The scrubber and the transport alone, the rows below them off the foot of the screen.
        case slim
        /// Nothing: the words have the screen until a touch.
        case hidden

        var place: CGFloat {
            switch self {
            case .full: 0
            case .slim: 1
            case .hidden: 2
            }
        }
    }

    /// How much of each part of the controls shows, from 0 to 1.
    struct Look: Equatable {
        /// The volume and the action row.
        let rows: CGFloat
        /// The two buttons that skip fifteen seconds.
        let skips: CGFloat
        /// Lyrics and Queue, which take the skip buttons' places when the rows below are gone.
        let toggles: CGFloat
        /// The controls as a whole.
        let controls: CGFloat
        /// Play and pause in the compact header, kept there once the controls are gone.
        let headerPlay: CGFloat
    }

    /// `place` is a level's place or anywhere between two of them.
    static func look(at place: CGFloat) -> Look {
        Look(
            rows: 1 - ramp(place, from: 0, to: 0.6),
            skips: 1 - ramp(place, from: 0.2, to: 0.6),
            toggles: ramp(place, from: 0.5, to: 1),
            controls: 1 - ramp(place, from: 1.1, to: 1.8),
            headerPlay: ramp(place, from: 1.2, to: 1.9)
        )
    }

    /// Where the controls stand, in points below their full place. `slim` and `hidden` are how far down those levels
    /// sit; past the full end the controls give a little, the way a scroll view's edge does.
    static func drop(at place: CGFloat, slim: CGFloat, hidden: CGFloat) -> CGFloat {
        if place < 0 { return -CGFloat(BehindTheSongSwipe.stretch(Double(-place * slim), limit: 36)) }
        if place <= 1 { return place * slim }
        return slim + min(place - 1, 1) * (hidden - slim)
    }

    /// The level a drag that let go at `place` settles on, `velocity` in points per second downward.
    static func settled(at place: CGFloat, velocity: CGFloat) -> Level {
        if velocity >= CGFloat(BehindTheSongSwipe.flick) { return .slim }
        if velocity <= -CGFloat(BehindTheSongSwipe.flick) { return .full }
        return place >= 0.5 ? .slim : .full
    }

    /// The size of a sung line on a page this wide, before the reader's text size: what a phone sings at on a phone,
    /// and larger as the page grows, so a wide page is filled by the words instead of by the room around them.
    static func lyricSize(pageWidth: CGFloat) -> CGFloat {
        guard pageWidth > 1 else { return 24 }
        return min(max((pageWidth * 0.07).rounded(), 24), 36)
    }

    /// The room under the queue's last row, so that Up Next can always come to rest at the top of the page with
    /// everything played before it out of sight above, however short it is.
    static func queueFoot(page: CGFloat, upNext: CGFloat, covered: CGFloat) -> CGFloat {
        max(page - upNext, covered)
    }

    static func ramp(_ value: CGFloat, from start: CGFloat, to end: CGFloat) -> CGFloat {
        min(max((value - start) / (end - start), 0), 1)
    }

    /// The rectangle `share` of the way from one to the other.
    static func between(_ from: CGRect, _ to: CGRect, _ share: CGFloat) -> CGRect {
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * share }
        return CGRect(
            x: mix(from.minX, to.minX), y: mix(from.minY, to.minY),
            width: mix(from.width, to.width), height: mix(from.height, to.height)
        )
    }
}
