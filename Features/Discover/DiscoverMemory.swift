import FlaccyCore
import Foundation

/// What Discover remembers of the person between launches: the album it picked each day of the last ninety, so a pick stays
/// for its day and does not come back soon, the ones it picked ahead for the days to come, and the albums they said no to.
/// It stays on this device. Mirrors `linux/library/src/discover/memory.rs`.
struct DiscoverMemory {

    /// An album that was a day's, by its id in the catalogue.
    private struct Shown: Codable {
        var day: Int64
        var album: String
    }

    private static let shownKey = "flaccy.discover.shown"
    private static let weekKey = "flaccy.discover.week"
    private static let dismissedKey = "flaccy.discover.dismissed"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The days gone by.
    private var shown: [Shown] { read(Self.shownKey) }

    /// The day it was last picked for and the ones after it.
    var week: [Discover.Leaf] { read(Self.weekKey) }

    private func read<Kept: Decodable>(_ key: String) -> [Kept] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Kept].self, from: $0) } ?? []
    }

    /// The album of `day`, when one was picked for it, on the day or ahead.
    func leaf(of day: Int64) -> Discover.Leaf? {
        week.first { $0.day == day }
    }

    /// The albums of the ninety days before `day`.
    func past(before day: Int64) -> Set<String> {
        let days = day - Int64(Discover.Taste.returnsAfter)..<day
        let gone = shown.map { ($0.day, $0.album) } + week.map { ($0.day, $0.id) }
        return Set(gone.filter { days.contains($0.0) }.map(\.1))
    }

    /// Takes in the albums of a week from the day it begins with, in place of what was picked ahead before. The days gone by
    /// stay known until their albums may come back.
    func lay(_ fresh: [Discover.Leaf]) {
        let old = week
        guard let first = fresh.first?.day, fresh != old else { return }
        let gone = shown + old.filter { $0.day < first }.map { Shown(day: $0.day, album: $0.id) }
        defaults.set(try? JSONEncoder().encode(gone.filter { $0.day >= first - Int64(Discover.Taste.returnsAfter) }), forKey: Self.shownKey)
        defaults.set(try? JSONEncoder().encode(fresh), forKey: Self.weekKey)
    }

    var dismissed: Set<String> {
        Set(defaults.stringArray(forKey: Self.dismissedKey) ?? [])
    }

    /// Says no to an album, or takes that back.
    func dismiss(_ album: String, _ isDismissed: Bool) {
        let albums = isDismissed ? dismissed.union([album]) : dismissed.subtracting([album])
        defaults.set(albums.sorted(), forKey: Self.dismissedKey)
    }
}
