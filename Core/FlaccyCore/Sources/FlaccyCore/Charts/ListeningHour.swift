import Foundation

/// An hour of the day, for the listening clock and the cards that name one.
public enum ListeningHour {

    /// The hour as the reader's own clock shows it: "1 PM" in the United States and "13 Uhr" in German, and with its minutes
    /// where the bare number would say nothing, "13:00" in Swedish and "13.00" in Finnish. Someone who set their device to 24
    /// hours reads those in every language.
    public static func label(_ hour: Int, locale: Locale = .autoupdatingCurrent) -> String {
        var style = Date.FormatStyle(locale: locale)
        style.timeZone = .gmt
        let time = Date(timeIntervalSinceReferenceDate: Double(hour) * 3_600)
        let short = time.formatted(style.hour())
        return short.contains(where: \.isLetter) ? short : time.formatted(style.hour().minute())
    }

    /// The hour with the most plays, the earliest of several, and none without a play.
    public static func peak(of plays: [Int]) -> Int? {
        guard let most = plays.max(), most > 0 else { return nil }
        return plays.firstIndex(of: most)
    }
}
