import Foundation

/// The days of a listening history as a grid, a column for each week from Sunday to Saturday with the newest at the end: how many
/// weeks it shows, how large a day is and where each of them lies.
///
/// A year has 53 such weeks and a long history many hundreds. Squeezed into one row all of them would leave a day no room, or run
/// off the end of the row with the newest, so where there is not room for every week at a size people can tell apart the oldest are
/// left out.
public struct StreakCalendar: Equatable, Sendable {

    public static let daysInWeek = 7

    /// The Sunday the first column begins with.
    public let firstDay: Date
    public let today: Date
    public let weeks: Int
    /// The side of the square a day is drawn as.
    public let cell: Double
    /// From one week to the next.
    public let weekStep: Double
    /// From one day to the one below it.
    public let dayStep: Double

    private let width: Double
    private let calendar: Calendar

    private static let widestGap = 3.0
    private static let gapShare = 0.28
    private static let labelGap = 4.0

    /// - Parameters:
    ///   - width: the room for the columns.
    ///   - cells: the smallest and the largest a day may be drawn. The smallest decides how many weeks fit.
    ///   - earliest: the first day with a play.
    ///   - leastWeeks: how many weeks were looked up in any case. A week from before them is not shown, since it would look silent
    ///     when nobody has asked.
    public init?(width: Double, cells: ClosedRange<Double>, earliest: Date?, leastWeeks: Int, now: Date, calendar: Calendar) {
        let today = calendar.startOfDay(for: now)
        guard width >= cells.lowerBound, let newest = Self.sunday(onOrBefore: today, in: calendar) else { return nil }
        let oldest = earliest.flatMap { Self.sunday(onOrBefore: $0, in: calendar) } ?? newest
        let known = max((calendar.dateComponents([.day], from: oldest, to: newest).day ?? 0) / Self.daysInWeek + 1, leastWeeks, 1)
        let leastGap = Self.gap(beside: cells.lowerBound)
        let fitting = max(Int((width + leastGap) / (cells.lowerBound + leastGap)), 1)
        let weeks = min(known, fitting)
        guard let firstDay = calendar.date(byAdding: .day, value: -Self.daysInWeek * (weeks - 1), to: newest) else { return nil }

        let cell = min(max(Self.cell(filling: width, weeks: weeks), cells.lowerBound), cells.upperBound)
        let gap = Self.gap(beside: cell)
        self.firstDay = firstDay
        self.today = today
        self.weeks = weeks
        self.cell = cell
        self.width = width
        self.calendar = calendar
        dayStep = cell + gap
        weekStep = fitting < known && weeks > 1 ? (width - cell) / Double(weeks - 1) : cell + gap
    }

    /// How high the seven days of a week are.
    public var height: Double { dayStep * Double(Self.daysInWeek - 1) + cell }

    /// The day in a column and a row, or nil where it is still to come.
    public func day(week: Int, weekday: Int) -> Date? {
        guard let day = calendar.date(byAdding: .day, value: week * Self.daysInWeek + weekday, to: firstDay), day <= today else { return nil }
        return day
    }

    /// The names of the months above the weeks they begin in, `measure` telling how wide each is drawn.
    public func months(measure: (Date) -> Double) -> [(day: Date, x: Double)] {
        let starts = (0..<weeks).compactMap { week -> (day: Date, x: Double)? in
            guard let sunday = calendar.date(byAdding: .day, value: week * Self.daysInWeek, to: firstDay) else { return nil }
            let before = calendar.date(byAdding: .day, value: -Self.daysInWeek, to: sunday)
            let isNew = week == 0 || before.map { calendar.component(.month, from: $0) } != calendar.component(.month, from: sunday)
            return isNew ? (sunday, Double(week) * weekStep) : nil
        }
        let places = Self.labelPlaces(starts: starts.map(\.x), widths: starts.map { measure($0.day) }, room: width)
        return zip(starts, places).compactMap { start, place in place.map { (start.day, $0) } }
    }

    /// Where each of a row of labels goes, or nil for one that would run into the next. The newest comes first: it moves back from
    /// the end of the row where it would be cut there, and an older one that is in its way is left out.
    public static func labelPlaces(starts: [Double], widths: [Double], room: Double) -> [Double?] {
        var places = [Double?](repeating: nil, count: starts.count)
        var end = room
        var newest = true
        for index in starts.indices.reversed() {
            let start = newest ? min(starts[index], room - widths[index]) : starts[index]
            guard start >= 0, start + widths[index] <= end else { continue }
            places[index] = start
            end = start - labelGap
            newest = false
        }
        return places
    }

    private static func gap(beside cell: Double) -> Double {
        min(cell * gapShare, widestGap)
    }

    /// The largest square at which `weeks` columns and the gaps between them are no wider than `width`.
    private static func cell(filling width: Double, weeks: Int) -> Double {
        let gaps = Double(weeks - 1)
        let besideWideGaps = (width - gaps * widestGap) / Double(weeks)
        return besideWideGaps * gapShare >= widestGap ? besideWideGaps : width / (Double(weeks) + gaps * gapShare)
    }

    private static func sunday(onOrBefore date: Date, in calendar: Calendar) -> Date? {
        let day = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: 1 - calendar.component(.weekday, from: day), to: day)
    }
}
