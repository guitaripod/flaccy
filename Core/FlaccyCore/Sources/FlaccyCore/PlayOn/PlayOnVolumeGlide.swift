import Foundation

/// How a computer reaches a volume another device sets: over a fifth of a second. A finger on another device's slider sends
/// a level at most four times a second, and each one would be heard as a step. Mirrored in
/// `linux/shared/src/play_on/volume_glide.rs`.
public nonisolated enum PlayOnVolumeGlide {

    public static let steps = 14
    public static let stepLength = Duration.milliseconds(16)

    /// The level to play at after `step` of the glide's steps; the last is exactly `end`.
    public static func level(from start: Float, to end: Float, step: Int) -> Float {
        guard step < steps else { return end }
        return start + (end - start) * Float(max(step, 0)) / Float(steps)
    }
}
