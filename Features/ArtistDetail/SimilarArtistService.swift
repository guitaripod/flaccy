import FlaccyCore
import Foundation

/// Finds artists similar to a seed artist that already exist in the local
/// library, using `artist.getSimilar` intersected with local artists and
/// weighted by Last.fm match score. Similar lists are cached for 30 days.
nonisolated final class SimilarArtistService: @unchecked Sendable {

    static let shared = SimilarArtistService()

    private let db = DatabaseManager.shared
    private let lastFM = LastFMService.shared
    private let cacheLifetime: TimeInterval = 30 * 24 * 3600

    private init() {}

    /// The similar artists the library holds, each once under the name it lists them by and never `artist` itself, best
    /// match first.
    func similarArtistsInLibrary(toArtist artist: String) async -> [(name: String, match: Double)] {
        let similar = await similarArtists(toArtist: artist)
        guard !similar.isEmpty else { return [] }
        let roster = await MainActor.run { Library.shared.artistRoster }
        return Self.listed(similar, besides: artist, in: roster)
    }

    static func listed(
        _ similar: [(name: String, match: Double)], besides artist: String, in roster: ArtistRoster
    ) -> [(name: String, match: Double)] {
        var seen: Set = [ArtistNames.key(artist)]
        return similar.compactMap { entry in
            guard let name = roster.listedName(for: entry.name),
                  seen.insert(ArtistNames.key(entry.name)).inserted else { return nil }
            return (name: name, match: entry.match)
        }
    }

    /// The artists Last.fm calls similar, in the library or not, best match first. With `cachedOnly`, only the lists
    /// already cached count and nothing is fetched. Nobody is similar to a compilation's credit or to a name that
    /// stands in for a missing one.
    func similarArtists(toArtist artist: String, cachedOnly: Bool = false) async -> [(name: String, match: Double)] {
        guard CatalogMatch.isSomebody(artist) else { return [] }
        return cachedOnly ? storedSimilar(artist: artist) : await cachedSimilar(artist: artist)
    }

    private func storedSimilar(artist: String) -> [(name: String, match: Double)] {
        let fresherThan = Date().addingTimeInterval(-cacheLifetime)
        let cached = (try? db.fetchCachedSimilarArtists(artist: artist, fresherThan: fresherThan)) ?? []
        return cached.map { (name: $0.similarName, match: $0.match) }
    }

    private func cachedSimilar(artist: String) async -> [(name: String, match: Double)] {
        let stored = storedSimilar(artist: artist)
        if !stored.isEmpty { return stored }

        let fetched = await lastFM.fetchSimilarArtists(artist: artist, limit: 100)
        if !fetched.isEmpty {
            try? db.saveSimilarArtists(artist: artist, entries: fetched)
        }
        return fetched
    }
}
