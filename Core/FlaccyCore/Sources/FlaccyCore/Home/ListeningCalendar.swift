import Foundation

extension Calendar {

    /// The calendar years of listening are counted in: the one the phone is set to, so that a year in music is the year
    /// its owner lives by, whether they write 2026, 2569 or 1448.
    public static var listening: Calendar { listening(on: .current) }

    /// `phone` itself, or the Gregorian calendar with the same week and time zone where the number of a year does not
    /// say which year it is, as in Japan, where they start over with every emperor.
    static func listening(on phone: Calendar) -> Calendar {
        if phone.findsYearsByNumber(back: HomePlay.earliestDated) { return phone }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = phone.locale
        calendar.timeZone = phone.timeZone
        calendar.firstWeekday = phone.firstWeekday
        calendar.minimumDaysInFirstWeek = phone.minimumDaysInFirstWeek
        return calendar
    }

    /// How many months a year can have: twelve in most calendars, thirteen in the Hebrew, Coptic and Ethiopic ones.
    public var mostMonthsInAYear: Int { maximumRange(of: .month)?.count ?? 12 }

    private func findsYearsByNumber(back day: Date) -> Bool {
        guard let start = dateInterval(of: .year, for: day)?.start else { return false }
        return date(from: DateComponents(year: component(.year, from: day))) == start
    }
}
