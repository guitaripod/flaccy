import Foundation

/// Sound Check: every song played at the same loudness. Each song's measured
/// integrated loudness gives it a level, in tenths of a decibel like a song's
/// own volume, that brings it to the target; a quiet song is raised only as far
/// as its loudest sample allows, so normalizing never clips. The level adds to
/// the song's own volume and rides the same equalizer stage. Mirrored in Rust
/// as `linux/shared/src/equalizer/sound_check.rs`.
public enum SoundCheck {

    /// The loudness every song is brought to, the level Apple Music and most
    /// streaming services normalize to.
    public static let targetLUFS = -16.0

    /// A level for a measured song: 0 for silence, otherwise the distance to
    /// the target, raised no further than the song's peak leaves room for and
    /// kept inside what a song's own volume may span.
    public static func tenths(lufs: Double?, peak: Double) -> Int {
        guard let lufs, lufs.isFinite else { return 0 }
        var decibels = targetLUFS - lufs
        if decibels > 0 {
            let headroom = peak > 0 ? -20 * log10(peak) : 0
            decibels = min(decibels, max(headroom, 0))
        }
        return SongGain.clamped(Int((decibels * 10).rounded()))
    }

    /// The level a song plays at: its own volume, its album's and its Sound Check level together.
    public static func combined(songGain: Int, albumGain: Int = 0, soundCheck: Int) -> Int {
        SongGain.clamped(songGain + albumGain + soundCheck)
    }

    /// A measured loudness as people read it, "−9.8 LUFS", with the locale's
    /// decimal separator and a true minus sign.
    public static func label(lufs: Double, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 1
        formatter.maximumFractionDigits = 1
        let magnitude = formatter.string(from: NSNumber(value: abs(lufs))) ?? String(format: "%.1f", abs(lufs))
        let sign = lufs < -0.05 ? "\u{2212}" : ""
        return "\(sign)\(magnitude) LUFS"
    }
}
