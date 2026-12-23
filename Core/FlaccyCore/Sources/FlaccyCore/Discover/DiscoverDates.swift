import Foundation

extension Discover {

    /// The day a page is made for.
    public struct Day: Sendable, Hashable {
        /// The person's own date, "2026-12-23".
        public var date: String
        /// The listening day, from `DayStableOrder.day`.
        public var number: Int64

        public init(date: String, number: Int64) {
            self.date = date
            self.number = number
        }
    }

    /// Counts days between dates written "2026-12-23", which is how the catalogue has them and how a client names its own
    /// day.
    enum Dates {

        /// The days from 1970-01-01 to a full date, `nil` for one that stops short.
        static func days(_ date: String) -> Int? {
            let parts = date.split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
                  (1...12).contains(month), (1...31).contains(day) else { return nil }
            let shifted = month <= 2 ? year - 1 : year
            let era = (shifted >= 0 ? shifted : shifted - 399) / 400
            let yearOfEra = shifted - era * 400
            let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
            let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
            return era * 146_097 + dayOfEra - 719_468
        }

        /// How many days `date` lies after `today`, negative for one gone by.
        static func ahead(_ date: String, of today: String) -> Int? {
            guard let one = days(date), let other = days(today) else { return nil }
            return one - other
        }
    }
}
