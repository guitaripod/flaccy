import CoreGraphics

/// Where an arrow key goes on a page: from one thing to the nearest on that side of it.
public enum KeyWalk {

    public enum Step: Sendable, CaseIterable {
        case left
        case right
        case up
        case down
    }

    /// How far two things may reach into each other and still stand one after the other.
    private static let slack: CGFloat = 8

    /// The one of `places` an arrow goes to from `here`, or `nil` where nothing stands on that side. Places are a window's,
    /// so y grows upwards. Sideways only what stands beside `here` counts. Upwards and downwards the nearest is taken, and
    /// what stands off to a side is twice as far as it looks.
    public static func next(_ step: Step, from here: CGRect, among places: [CGRect]) -> Int? {
        places.indices
            .compactMap { place in distance(step, from: here, to: places[place]).map { (place, $0) } }
            .min { $0.1 < $1.1 }?.0
    }

    private static func distance(_ step: Step, from here: CGRect, to there: CGRect) -> CGFloat? {
        let ahead = switch step {
        case .left: here.minX - there.maxX
        case .right: there.minX - here.maxX
        case .up: there.minY - here.maxY
        case .down: here.minY - there.maxY
        }
        guard ahead > -slack else { return nil }
        let isSideways = step == .left || step == .right
        let shared = isSideways
            ? min(here.maxY, there.maxY) - max(here.minY, there.minY)
            : min(here.maxX, there.maxX) - max(here.minX, there.minX)
        guard shared > 0 || !isSideways else { return nil }
        let smaller = isSideways ? min(here.height, there.height) : min(here.width, there.width)
        let crooked = slack * (1 - max(shared, 0) / max(smaller, 1))
        let start = isSideways ? abs(here.maxY - there.maxY) : abs(here.minX - there.minX)
        return max(ahead, 0) + 2 * max(-shared, 0) + crooked + start / 1000
    }
}
