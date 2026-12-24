import Foundation

/// The wording of the line under the Songs table: how many songs are in view
/// and how long they run, or the same for the rows the person has selected.
enum SongsStatusFormat {

    static func summary(count: Int, seconds: TimeInterval) -> String {
        count == 1
            ? String(localized: "1 song · \(duration(seconds))").dotsKept
            : String(localized: "\(count) songs · \(duration(seconds))").dotsKept
    }

    static func selection(count: Int, seconds: TimeInterval) -> String {
        String(localized: "\(count) selected · \(duration(seconds))").dotsKept
    }

    /// Whole days and hours once past a day, whole hours and minutes once past
    /// an hour, minutes below that; every unit is truncated, never rounded up,
    /// so the line never claims more listening than the list holds. Only what
    /// plays for less than a minute counts as one.
    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.down))
        if total >= 86_400 {
            return String(localized: "\(total / 86_400) d \(total % 86_400 / 3_600) hr")
        }
        return LengthCopy.length(minutes: total > 0 ? max(total / 60, 1) : 0)
    }
}
