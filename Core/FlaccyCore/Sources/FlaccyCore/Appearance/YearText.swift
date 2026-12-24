import Foundation

extension Int {

    /// A year as the language writes one: in its own digits and never grouped, so "2026" rather than "2,026", and
    /// "٢٠٢٦" where Arabic digits are read.
    public func asYear(in locale: Locale = .current) -> String {
        formatted(.number.grouping(.never).locale(locale))
    }
}
