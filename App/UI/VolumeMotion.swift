import CoreGraphics
import Foundation

/// A spring that can be caught and sent somewhere else at any moment, keeping the speed it had.
nonisolated struct VolumeSpring: Equatable, Sendable {

    /// The longest time one frame may move the spring by, so a late frame is made up for and never jumps.
    static let longestFrame: TimeInterval = 1.0 / 30.0
    private static let step: TimeInterval = 1.0 / 480.0

    private(set) var value: CGFloat
    private(set) var velocity: CGFloat = 0
    var target: CGFloat
    var stiffness: CGFloat
    var damping: CGFloat

    init(at value: CGFloat, stiffness: CGFloat, damping: CGFloat) {
        self.value = value
        target = value
        self.stiffness = stiffness
        self.damping = damping
    }

    /// Puts the spring at rest where it is told.
    mutating func place(at value: CGFloat) {
        self.value = value
        target = value
        velocity = 0
    }

    mutating func advance(by time: TimeInterval) {
        var left = min(max(time, 0), Self.longestFrame)
        while left > 0 {
            let slice = CGFloat(min(left, Self.step))
            velocity += (stiffness * (target - value) - damping * velocity) * slice
            value += velocity * slice
            left -= Self.step
        }
    }

    /// Whether what is left to move is under `tolerance`; the spring is then put exactly on its target.
    mutating func settles(within tolerance: CGFloat) -> Bool {
        guard abs(target - value) < tolerance, abs(velocity) < tolerance * 20 else { return false }
        place(at: target)
        return true
    }
}

/// One finger on a volume bar. The level moves by as far as the finger does, from wherever it came down, so a touch never
/// makes the music jump, and a pull past either end stretches the bar a little less for every point.
nonisolated struct VolumeDrag: Equatable, Sendable {

    static let longestStretch: CGFloat = 10

    let startLevel: Double
    let startX: CGFloat
    let width: CGFloat

    func level(at x: CGFloat) -> Double {
        min(max(reach(at: x), 0), 1)
    }

    /// How far the bar gives past its end: positive beyond full, negative beyond silence.
    func stretch(at x: CGFloat) -> CGFloat {
        let reach = reach(at: x)
        let past = CGFloat(reach - min(max(reach, 0), 1)) * width
        let give = Self.longestStretch * (1 - 1 / (abs(past) * 0.35 / Self.longestStretch + 1))
        return past < 0 ? -give : give
    }

    private func reach(at x: CGFloat) -> Double {
        guard width > 0 else { return startLevel }
        return startLevel + Double((x - startX) / width)
    }
}

/// The notches a finger feels along a volume bar, one every five percent, and the walls at both ends.
nonisolated struct VolumeNotches: Equatable, Sendable {

    enum Feel: Equatable, Sendable {
        case notch
        case silence
        case full
    }

    static let count = 20.0

    private var notch: Double
    private var wall: Feel?

    init(at level: Double) {
        notch = (level * Self.count).rounded()
        wall = Self.wall(at: level)
    }

    /// What the finger feels on arriving at `level`, or nil between notches. A finger trembling on the border of two notches
    /// feels one, not a rattle.
    mutating func arrive(at level: Double) -> Feel? {
        let reached = Self.wall(at: level)
        defer { wall = reached }
        if let reached {
            notch = (level * Self.count).rounded()
            return reached == wall ? nil : reached
        }
        guard abs(level * Self.count - notch) >= 0.7 else { return nil }
        notch = (level * Self.count).rounded()
        return .notch
    }

    private static func wall(at level: Double) -> Feel? {
        if level <= 0 { return .silence }
        return level >= 1 ? .full : nil
    }
}
