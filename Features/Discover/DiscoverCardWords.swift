import FlaccyCore
import Foundation

/// What a card says of an album on a shelf of Discover, the same on the iPhone, the iPad and the Mac.
nonisolated struct DiscoverCardWords: Hashable, Sendable {

    let title: String
    let artist: String
    /// The line under the artist: why it is here, when it comes, or its year and its genre.
    let line: String
    /// Whether the line speaks of the person's own shelves and not of the album.
    let isAboutThem: Bool
    private let card: Discover.Card
    private let album: Discover.Album
    private let isWanted: Bool

    /// The whole card in one sentence, for VoiceOver, put together when it is asked for.
    var spoken: String { Self.spoken(card, album, line: line, isWanted: isWanted) }

    init(_ card: Discover.Card, on kind: Discover.ShelfKind?, in world: Discover.World, _ person: Discover.Person, _ day: Discover.Day) {
        let album = world.album(card.album)
        let place = person.place(world, card.album)
        title = album.title
        artist = album.credit
        line = Self.line(card, on: kind, album, in: world, place, day)
        isAboutThem = card.years == nil && (card.shelf != nil || place != .none && place != .wanted)
        (self.card, self.album, isWanted) = (card, album, place == .wanted)
    }

    /// The words of an album the catalogue does not hold.
    init(unlisted album: Discover.Album, at place: Discover.Place) {
        title = album.title
        artist = album.credit
        line = Self.facts(album, in: nil).joinedByDots()
        isAboutThem = false
        (card, self.album, isWanted) = (Discover.Card(album: -1), album, place == .wanted)
    }

    private static func line(
        _ card: Discover.Card, on kind: Discover.ShelfKind?, _ album: Discover.Album, in world: Discover.World, _ place: Discover.Place, _ day: Discover.Day
    ) -> String {
        if let years = card.years { return DiscoverCopy.age(years) }
        if place == .owned { return DiscoverCopy.inYourLibrary }
        if place == .held { return DiscoverCopy.youOwnThis }
        if case .part(let songs) = place { return String(localized: "You have \(songs) of \(album.songs) songs") }
        if let shelf = card.shelf { return DiscoverCopy.ownedOf(shelf.have, shelf.of) }
        if album.isComing(day.date) { return DiscoverCopy.soon(album.date, on: day) }
        if kind == .forYou, let artist = card.because { return DiscoverCopy.like(world.catalog.artists[artist].name) }
        return facts(album, in: world).joinedByDots()
    }

    /// "2007" and "Art Rock", as much of it as is known.
    static func facts(_ album: Discover.Album, in world: Discover.World?) -> [String] {
        let genre = world.flatMap { world in album.genres.first.map { world.catalog.genres[$0].name } }
        return [album.year > 0 ? album.year.asYear() : nil, genre].compactMap(\.self)
    }

    private static func spoken(_ card: Discover.Card, _ album: Discover.Album, line: String, isWanted: Bool) -> String {
        var parts: [String] = []
        if card.rank > 0 { parts.append(String(localized: "Number \(card.rank)")) }
        parts.append(String(localized: "\(album.title) by \(album.credit)"))
        if !line.isEmpty { parts.append(line) }
        if album.score > 0 { parts.append(String(localized: "critics \(album.score) out of 100")) }
        if let moved = moved(card.moved) { parts.append(moved) }
        if isWanted { parts.append(DiscoverCopy.onYourWantlist) }
        return parts.joined(separator: ", ")
    }

    /// How a place in a ranking is spoken of, `nil` when nothing is said of it.
    static func moved(_ move: Discover.Move) -> String? {
        switch move {
        case .unsaid, .same: nil
        case .new: String(localized: "new on the list")
        case .up(let places): String(localized: "up \(places)")
        case .down(let places): String(localized: "down \(places)")
        }
    }
}
