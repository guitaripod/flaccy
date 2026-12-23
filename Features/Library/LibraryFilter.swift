import Foundation

/// A quick pivot applied live to the current Albums/Songs segment, surfaced as a
/// row of glass capsule chips beneath the navigation bar and persisted across
/// launches. All filters read local state only (DB codec/date/loved columns and
/// scrobble stats), so they work offline.
nonisolated enum LibraryFilter: String, CaseIterable, Sendable {
    case all
    case lossless
    case offline
    case recentlyAdded
    case recentlyPlayed
    case favorites
    case rediscover

    private static let storageKey = "libraryFilter"

    static var persisted: LibraryFilter {
        LibraryFilter(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .all
    }

    func persist() {
        UserDefaults.standard.set(rawValue, forKey: Self.storageKey)
    }

    var displayName: String {
        switch self {
        case .all: String(localized: "All")
        case .lossless: String(localized: "Lossless")
        case .offline: String(localized: "Offline")
        case .recentlyAdded: String(localized: "Recently Added")
        case .recentlyPlayed: String(localized: "Recently Played")
        case .favorites: String(localized: "Favorites")
        case .rediscover: String(localized: "Rediscover")
        }
    }

    var icon: String {
        switch self {
        case .all: "square.stack"
        case .lossless: "waveform.badge.magnifyingglass"
        case .offline: "arrow.down.circle"
        case .recentlyAdded: "calendar.badge.plus"
        case .recentlyPlayed: "clock.arrow.circlepath"
        case .favorites: "heart.fill"
        case .rediscover: "sparkle.magnifyingglass"
        }
    }

    /// Whether this chip is offered for the given segment. Rediscover is
    /// album-driven; the pivots are meaningless for artists, genres and playlists.
    func isAvailable(in segment: LibraryViewModel.Segment) -> Bool {
        switch segment {
        case .albums, .songs:
            return true
        case .artists, .genres, .playlists:
            return self == .all
        }
    }
}
