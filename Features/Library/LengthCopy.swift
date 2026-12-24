import Foundation

/// How long music lasts, in the same words on every page: "38 min", "1 hr 38 min", "2 hr". Linux says it in
/// `linux/shared/src/length_copy.rs`.
nonisolated enum LengthCopy {

    /// Whole minutes as people say them; an hour on the dot goes without its zero minutes.
    static func length(minutes: Int) -> String {
        let (hours, rest) = minutes.quotientAndRemainder(dividingBy: 60)
        if hours == 0 { return String(localized: "\(rest) min") }
        if rest == 0 { return String(localized: "\(hours) hr") }
        return String(localized: "\(hours) hr \(rest) min")
    }

    /// How much of it is still to come: "18 min left", "1 hr 5 min left".
    static func left(minutes: Int) -> String {
        let (hours, rest) = minutes.quotientAndRemainder(dividingBy: 60)
        if hours == 0 { return String(localized: "\(rest) min left") }
        if rest == 0 { return String(localized: "\(hours) hr left") }
        return String(localized: "\(hours) hr \(rest) min left")
    }
}
