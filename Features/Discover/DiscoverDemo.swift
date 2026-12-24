#if DEBUG
import FlaccyCore
import Foundation

/// Finds what a capture of Discover asks for by name, the same words on the iPhone, the iPad and the Mac.
enum DiscoverDemo {

    /// The best known album of a title, or the day's album for an empty one.
    static func album(_ title: String) -> Discover.Album? {
        guard let world = DiscoverStore.shared.edition?.world else { return nil }
        if title.isEmpty { return DiscoverStore.shared.pick.map { world.album($0.album) } }
        return world.catalog.albums.filter { $0.title.caseInsensitiveCompare(title) == .orderedSame }.max { $0.popularity < $1.popularity }
    }

    /// `everything`, `decade 1970`, `prize 3`, `artist Portishead`, or the key of a shelf the page holds.
    static func wall(_ value: String) -> DiscoverWall? {
        guard let world = DiscoverStore.shared.edition?.world else { return nil }
        let words = value.split(separator: " ", maxSplits: 1).map(String.init)
        switch words.first {
        case nil, "everything": return .everything
        case "decade": return words.last.flatMap(Int.init).map(DiscoverWall.decade)
        case "prize": return words.last.flatMap(Int.init).map(DiscoverWall.prize)
        case "artist": return world.catalog.artists.firstIndex { $0.name == words.last }.map(DiscoverWall.artist)
        default:
            let page = Discover.Page(world, DiscoverStore.shared.person, DiscoverStore.shared.day, family: nil, today: nil)
            return page.shelves.first { $0.kind.key == value }.map { .shelf($0.kind) }
        }
    }

    static func family(_ value: String) -> Discover.Family? {
        Discover.Family.allCases.first { "\($0)" == value }
    }
}
#endif
