import FlaccyCore
import Foundation

/// Plays in words, as their number asks for them: "1 play", "5 plays", "1.5K plays" on a card.
nonisolated enum PlaysCopy {

    static func short(_ plays: Int) -> String {
        plays < 1_000
            ? String(localized: "\(plays) plays")
            : String(localized: "\(RecapFormat.compact(plays)) plays")
    }

    static func short(_ plays: Int, by artist: String) -> String {
        plays < 1_000
            ? String(localized: "\(artist) · \(plays) plays").dotsKept
            : String(localized: "\(artist) · \(RecapFormat.compact(plays)) plays").dotsKept
    }

    /// What VoiceOver says of the listening clock, whose picture is the plays of each hour of the day.
    static func clock(_ plays: [Int]) -> String {
        guard let peak = ListeningHour.peak(of: plays) else { return String(localized: "Listening clock, no plays yet") }
        return String(localized: "Listening clock. Peak hour \(ListeningHour.label(peak)) with \(plays[peak]) plays.")
    }
}
