import FlaccyCore
import Foundation

/// What Discover remembers of the person between launches: the album it picked each day of the last ninety, so a pick stays
/// for its day and does not come back soon, and the albums they said no to. It stays on this device.
struct DiscoverMemory {

    /// An album that was a day's pick, and the artist of theirs that led to it, by their ids in the catalogue.
    struct Shown: Codable, Equatable {
        var day: Int64
        var album: String
        var because: String?
    }

    private static let shownKey = "flaccy.discover.shown"
    private static let dismissedKey = "flaccy.discover.dismissed"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private var shown: [Shown] {
        defaults.data(forKey: Self.shownKey).flatMap { try? JSONDecoder().decode([Shown].self, from: $0) } ?? []
    }

    /// The pick of `day`, when one was made.
    func pick(of day: Discover.Day) -> Shown? {
        shown.first { $0.day == day.number }
    }

    /// The albums picked in the ninety days before `day`.
    func past(before day: Discover.Day) -> Set<String> {
        let first = day.number - Int64(Discover.Taste.returnsAfter)
        return Set(shown.filter { (first..<day.number).contains($0.day) }.map(\.album))
    }

    /// Remembers `pick` as the one of `day`, in place of any other, and forgets those old enough to come back.
    func remember(_ pick: Shown) {
        let first = pick.day - Int64(Discover.Taste.returnsAfter)
        let kept = shown.filter { $0.day != pick.day && $0.day >= first } + [pick]
        defaults.set(try? JSONEncoder().encode(kept), forKey: Self.shownKey)
    }

    var dismissed: Set<String> {
        Set(defaults.stringArray(forKey: Self.dismissedKey) ?? [])
    }

    func dismiss(_ album: String) {
        defaults.set(dismissed.union([album]).sorted(), forKey: Self.dismissedKey)
    }

    func bringBack(_ album: String) {
        defaults.set(dismissed.subtracting([album]).sorted(), forKey: Self.dismissedKey)
    }
}
