import FlaccyCore
import Foundation

/// The run of names a CarPlay list files under one index letter.
nonisolated struct CarPlayShelf<Element>: Sendable where Element: Sendable {
    let letter: String
    let elements: [Element]
}

/// How a long alphabetical list fits the car: as one list with a section per letter while the car takes that many
/// rows and sections, or as a list of letters that each open their own list once it does not.
nonisolated enum CarPlayLayout<Element>: Sendable where Element: Sendable {
    case sections([CarPlayShelf<Element>])
    case letters([CarPlayShelf<Element>])
}

/// An artist as the car lists them: the release credit the library groups albums by, with that artist's albums.
nonisolated struct CarPlayArtist: Sendable, Hashable {
    let name: String
    let albums: [Album]

    var tracks: [Track] { albums.flatMap(\.tracks) }

    static func == (lhs: CarPlayArtist, rhs: CarPlayArtist) -> Bool { lhs.name == rhs.name }
    func hash(into hasher: inout Hasher) { hasher.combine(name) }
}

/// The library put in the order the car shows it, worked out apart from CarPlay itself so it can be tested and run
/// off the main thread: albums and artists in the reader's own alphabetical order, filed under index letters and cut
/// to the rows and sections a car accepts.
nonisolated enum CarPlayCatalog {

    static func albums(_ albums: [Album], collation: LibraryCollation = .current) -> [Album] {
        collation.sorted(albums) { [$0.title, $0.artist] }
    }

    /// One entry per release credit, compared the way the index files names so "the beatles" and "The Beatles" meet,
    /// with the albums oldest first and the spelling the most albums use.
    static func artists(_ albums: [Album], collation: LibraryCollation = .current) -> [CarPlayArtist] {
        var groups: [String: [Album]] = [:]
        for album in albums where !album.artist.trimmingCharacters(in: .whitespaces).isEmpty {
            groups[collation.key(album.artist), default: []].append(album)
        }
        let artists = groups.values.map { members in
            CarPlayArtist(name: mostUsedSpelling(members.map(\.artist)), albums: chronological(members, collation: collation))
        }
        return collation.sorted(artists) { [$0.name] }
    }

    static func shelves<Element: Sendable>(
        _ elements: [Element], collation: LibraryCollation = .current, name: (Element) -> String
    ) -> [CarPlayShelf<Element>] {
        var shelves: [CarPlayShelf<Element>] = []
        var letter: String?
        var run: [Element] = []
        for element in elements {
            let next = collation.indexLetter(of: name(element))
            if next != letter, let letter, !run.isEmpty {
                shelves.append(CarPlayShelf(letter: letter, elements: run))
                run = []
            }
            letter = next
            run.append(element)
        }
        if let letter, !run.isEmpty { shelves.append(CarPlayShelf(letter: letter, elements: run)) }
        return shelves
    }

    /// Sections while every row and section fits, letters otherwise, each letter cut to what one list may hold.
    static func layout<Element: Sendable>(
        _ shelves: [CarPlayShelf<Element>], maximumItems: Int, maximumSections: Int
    ) -> CarPlayLayout<Element> {
        let rows = shelves.reduce(0) { $0 + $1.elements.count }
        if rows <= maximumItems, shelves.count <= maximumSections { return .sections(shelves) }
        let fitted = shelves.prefix(max(maximumItems, 1)).map { shelf in
            CarPlayShelf(letter: shelf.letter, elements: Array(shelf.elements.prefix(max(maximumItems, 1))))
        }
        return .letters(fitted)
    }

    private static func chronological(_ albums: [Album], collation: LibraryCollation) -> [Album] {
        let titled = collation.sorted(albums) { [$0.title] }
        return titled.enumerated().sorted { lhs, rhs in
            switch (year(of: lhs.element), year(of: rhs.element)) {
            case let (left?, right?) where left != right: left < right
            case (.some, nil): true
            case (nil, .some): false
            default: lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    private static func year(of album: Album) -> Int? {
        album.year.flatMap { Int($0.prefix(4)) }
    }

    private static func mostUsedSpelling(_ names: [String]) -> String {
        var counts: [String: Int] = [:]
        for name in names { counts[name, default: 0] += 1 }
        return counts.max { lhs, rhs in lhs.value == rhs.value ? lhs.key > rhs.key : lhs.value < rhs.value }?.key ?? names[0]
    }
}
