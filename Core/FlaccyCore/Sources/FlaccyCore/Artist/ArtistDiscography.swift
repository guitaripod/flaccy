import Foundation

/// What kind of record a release is. Mirrors `linux/shared/src/artist/discography.rs`.
public enum ReleaseKind: String, Sendable, CaseIterable, Codable {
    case album
    case ep
    case single
    case live
    case compilation

    /// The industry's line between a single or EP and an album.
    static let albumMinutes = 30.0
    static let longTrackMinutes = 10.0

    static let liveMarkers = ["(live", "[live", "- live", "live at ", "live in ", "live from ", "unplugged", "in concert", "live!"]
    static let compilationMarkers = [
        "greatest hits", "best of", "anthology", "the essential", "the very best", "singles collection", "complete singles",
    ]

    /// A record's kind by the rule the stores give distributors: up to three songs under thirty minutes is a single
    /// (an EP if one runs ten minutes or more), up to six under thirty minutes an EP, anything longer an album. Live
    /// recordings and best-ofs are told by their titles first.
    public static func of(title: String, trackSeconds: [Double]) -> ReleaseKind {
        let lowered = title.lowercased()
        if liveMarkers.contains(where: lowered.contains) { return .live }
        if compilationMarkers.contains(where: lowered.contains) { return .compilation }
        let minutes = trackSeconds.reduce(0, +) / 60
        let longest = (trackSeconds.max() ?? 0) / 60
        switch trackSeconds.count {
        case 0: return .album
        case 1...3 where minutes < albumMinutes && longest < longTrackMinutes: return .single
        case 1...6 where minutes < albumMinutes: return .ep
        default: return .album
        }
    }
}

/// The discography's chips, each gathering one or more kinds.
public enum ReleaseShelf: String, Sendable, CaseIterable {
    case all
    case albums
    case singlesAndEPs
    case live
    case compilations

    public func holds(_ kind: ReleaseKind) -> Bool {
        switch self {
        case .all: true
        case .albums: kind == .album
        case .singlesAndEPs: kind == .single || kind == .ep
        case .live: kind == .live
        case .compilations: kind == .compilation
        }
    }

    /// The chips a discography shows: All, then each shelf that holds something, only when there are two or more.
    public static func chips(for kinds: [ReleaseKind]) -> [ReleaseShelf] {
        let present = [ReleaseShelf.albums, .singlesAndEPs, .live, .compilations].filter { shelf in kinds.contains(where: shelf.holds) }
        return present.count > 1 ? [.all] + present : []
    }
}

/// What the hero says the library holds of an artist: their own records, or only the ones they appear on.
public enum ArtistReleaseCount: Sendable, Equatable {
    case none
    case appearsOn(Int)
    case albums(Int)
    case releases(Int)
}

/// One of an artist's records as the discography weighs it.
public struct ArtistRelease: Sendable, Equatable {
    public var title: String
    public var yearTag: String?
    /// When its newest song joined the library.
    public var latestAdded: Int64
    public var plays: Int

    public init(title: String, yearTag: String?, latestAdded: Int64, plays: Int) {
        self.title = title
        self.yearTag = yearTag
        self.latestAdded = latestAdded
        self.plays = plays
    }

    public var year: Int? { ArtistDiscography.year(of: yearTag) }
}

/// The artist page's rules for records: years, order, the two featured records and the count the hero states.
public enum ArtistDiscography {
    /// The leading four-digit year of a tag like "1991" or "1991-08-12".
    public static func year(of tag: String?) -> Int? {
        guard let tag = tag?.trimmingCharacters(in: .whitespaces) else { return nil }
        let digits = tag.prefix(4)
        guard digits.count == 4, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(digits)
    }

    /// Positions in `releases`, newest first; undated records last, by title.
    public static func newestFirst(_ releases: [ArtistRelease]) -> [Int] {
        releases.indices.sorted { lhs, rhs in
            let left = releases[lhs].year ?? .min
            let right = releases[rhs].year ?? .min
            if left != right { return left > right }
            return releases[lhs].title.lowercased().unicodeScalars.lexicographicallyPrecedes(releases[rhs].title.lowercased().unicodeScalars)
        }
    }

    /// The newest dated release, then the one the person plays most when that is another record and has been played.
    public static func featured(_ releases: [ArtistRelease]) -> (latest: Int?, favourite: Int?) {
        let latest = releases.indices.filter { releases[$0].year != nil }.max { lhs, rhs in
            (releases[lhs].year ?? 0, releases[lhs].latestAdded, lhs) < (releases[rhs].year ?? 0, releases[rhs].latestAdded, rhs)
        }
        let favourite = releases.indices.filter { $0 != latest && releases[$0].plays > 0 }.max { lhs, rhs in
            releases[lhs].plays != releases[rhs].plays ? releases[lhs].plays < releases[rhs].plays : lhs > rhs
        }
        return (latest, favourite)
    }

    /// Albums when every record of theirs is one, releases otherwise; the records they appear on without one of their own.
    public static func count(credited: [ReleaseKind], appearsOn: Int) -> ArtistReleaseCount {
        if credited.isEmpty { return appearsOn > 0 ? .appearsOn(appearsOn) : .none }
        return credited.allSatisfy { $0 == .album } ? .albums(credited.count) : .releases(credited.count)
    }
}
