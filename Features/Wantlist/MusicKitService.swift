import Foundation
import MidgarCore
import MusicKit

/// Whether Flaccy may ask Apple Music for artwork it could not find anywhere
/// else. Off unless the user says otherwise, and never turned on implicitly:
/// a background enrichment pass must never be the thing that raises the
/// system's Apple Music permission alert.
nonisolated enum AppleMusicArtworkSetting {
    static let key = "useAppleMusicArtwork"

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: key) }

    static func set(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: key)
    }
}

nonisolated struct MusicKitSongMatch: Sendable {
    let title: String
    let artist: String
    let albumTitle: String
    let appleMusicURL: URL
}

nonisolated struct MusicKitAlbumMatch: Sendable {
    let title: String
    let artist: String
    let artworkURL: URL?
    let appleMusicURL: URL
}

/// How one Apple Music catalog search ended: a match, a catalog with nothing
/// that fits, a search that never completed, or no permission to search.
nonisolated enum MusicKitLookup<Match: Sendable>: Sendable {
    case found(Match)
    case notFound
    case failed
    case denied

    var match: Match? {
        if case .found(let match) = self { return match }
        return nil
    }

    /// The sentence that says why a search for `title` produced no match, or
    /// nil when it produced one.
    func missMessage(title: String) -> String? {
        switch self {
        case .found:
            nil
        case .notFound:
            String(localized: "\u{201C}\(title)\u{201D} isn't in the Apple Music catalog.")
        case .failed:
            String(localized: "Couldn't reach Apple Music. Check your connection and try again.")
        case .denied:
            String(localized: "Allow Apple Music access for Flaccy to look up \u{201C}\(title)\u{201D}.")
        }
    }
}

/// Asks the Apple Music catalog for the song, album or artist a person has. Its search answers with the nearest thing it
/// carries, so an answer counts only when `CatalogMatch` says it is the one asked for.
final class MusicKitService {

    static let shared = MusicKitService()

    /// The most answers Apple Music gives to one search. The record asked for is often behind its remixes and tributes.
    private nonisolated static let searchLimit = 25

    /// `NSCache` does its own locking, so the song cache is safe to use from the nonisolated lookups.
    private nonisolated(unsafe) let songCache = NSCache<NSString, CachedSongMatch>()

    /// The album counterpart of `songCache`, safe for the same reason.
    private nonisolated(unsafe) let albumCache = NSCache<NSString, CachedAlbumMatch>()

    private init() {
        songCache.countLimit = 200
        albumCache.countLimit = 100
    }

    var isAuthorized: Bool {
        MusicAuthorization.currentStatus == .authorized
    }

    nonisolated func requestAuthorizationIfNeeded() async -> Bool {
        let status = await MusicAuthorization.request()
        if status != .authorized {
            MidgarLog.notice("MusicKit authorization denied: \(status)", category: .content)
        }
        return status == .authorized
    }

    nonisolated func lookupSong(title: String, artist: String) async -> MusicKitLookup<MusicKitSongMatch> {
        let cacheKey = "\(artist.lowercased())|\(title.lowercased())" as NSString
        if let cached = songCache.object(forKey: cacheKey) {
            return .found(cached.match)
        }

        guard let wanted = CatalogMatch.Wanted(title: title, artist: artist) else { return .notFound }
        guard await requestAuthorizationIfNeeded() else { return .denied }

        do {
            for words in wanted.searches + [wanted.plainTitle] {
                var request = MusicCatalogSearchRequest(term: words, types: [Song.self])
                request.limit = Self.searchLimit
                let songs = Array(try await request.response().songs)
                let match = try await MetadataSources.shared.matching(wanted, among: songs) { ($0.title, $0.artistName) }
                guard let song = match, let url = song.url else { continue }

                let result = MusicKitSongMatch(
                    title: song.title,
                    artist: song.artistName,
                    albumTitle: song.albumTitle ?? "",
                    appleMusicURL: url
                )
                songCache.setObject(CachedSongMatch(match: result), forKey: cacheKey)
                return .found(result)
            }
            MidgarLog.debug("MusicKit: no song match for \(artist) - \(title)", category: .content)
            return .notFound
        } catch {
            MidgarLog.error("MusicKit song search failed: \(error.localizedDescription)", category: .content)
            return .failed
        }
    }

    /// The album in the catalog. `names` are other names of `artist` that are already known; without them MusicBrainz is
    /// asked when an album of that title turns up under another name.
    nonisolated func lookupAlbum(
        title: String, artist: String, names: [String] = []
    ) async -> MusicKitLookup<MusicKitAlbumMatch> {
        let cacheKey = "\(artist.lowercased())|\(title.lowercased())" as NSString
        if let cached = albumCache.object(forKey: cacheKey) {
            return .found(cached.match)
        }

        guard let wanted = CatalogMatch.Wanted(title: title, artist: artist)?.known(as: names) else { return .notFound }
        guard await requestAuthorizationIfNeeded() else { return .denied }

        do {
            for words in wanted.searches + [wanted.plainTitle] {
                var request = MusicCatalogSearchRequest(term: words, types: [MusicKit.Album.self])
                request.limit = Self.searchLimit
                let albums = Array(try await request.response().albums)
                let match = try await MetadataSources.shared.matching(wanted, among: albums) {
                    ($0.title, Self.credit(of: $0, asOn: wanted))
                }
                guard let album = match, let url = album.url else { continue }

                let result = MusicKitAlbumMatch(
                    title: album.title,
                    artist: album.artistName,
                    artworkURL: album.artwork?.url(width: 1600, height: 1600),
                    appleMusicURL: url
                )
                albumCache.setObject(CachedAlbumMatch(match: result), forKey: cacheKey)
                return .found(result)
            }
            MidgarLog.debug("MusicKit: no album match for \(artist) - \(title)", category: .content)
            return .notFound
        } catch {
            MidgarLog.error("MusicKit album search failed: \(error.localizedDescription)", category: .content)
            return .failed
        }
    }

    /// The credit an album answers with. Apple Music names a compilation's in the store's language ("Verschiedene
    /// Interpreten"), so for a compilation it is read off the album being one.
    private nonisolated static func credit(of album: MusicKit.Album, asOn wanted: CatalogMatch.Wanted) -> String {
        wanted.isByVariousArtists && album.isCompilation == true ? AlbumCredit.variousArtists : album.artistName
    }

    /// Apple Music's editorial picture of the artist, nil when it has none. Like `artworkForEnrichment`, it answers only
    /// once the person has turned the source on and access was granted, so a list of artists never raises the permission
    /// alert, and it throws when it could not say.
    nonisolated func fetchArtistImage(artist: String) async throws(EnrichmentFailure) -> Data? {
        guard CatalogMatch.isSomebody(artist), await isArtworkUsable() else { return nil }

        do {
            let act = ArtistNames.act(artist)
            var request = MusicCatalogSearchRequest(term: act, types: [MusicKit.Artist.self])
            request.limit = Self.searchLimit
            let artists = Array(try await request.response().artists)
            let match = try await MetadataSources.shared.matching(artist: act, among: artists) { $0.name }

            guard let artwork = match?.artwork?.url(width: 1024, height: 1024) else {
                MidgarLog.debug("MusicKit: no artist artwork for \(artist)", category: .content)
                return nil
            }
            return try await MetadataSources.shared.picture(at: artwork.absoluteString)
        } catch {
            MidgarLog.error("MusicKit artist image fetch failed: \(error.localizedDescription)", category: .content)
            throw error as? EnrichmentFailure ?? .transport
        }
    }

    /// The enrichment job's only door into Apple Music. It answers nil unless
    /// the user opted in *and* authorization has already been granted, so a
    /// background loop can never reach `MusicAuthorization.request()` and put a
    /// permission alert in front of somebody who was just browsing. A search
    /// that never completed throws, because it does not say that the catalog is
    /// without the album.
    nonisolated func artworkForEnrichment(
        title: String, artist: String, names: [String]
    ) async throws(EnrichmentFailure) -> Data? {
        guard await isArtworkUsable() else { return nil }
        switch await lookupAlbum(title: title, artist: artist, names: names) {
        case .found(let album):
            guard let artwork = album.artworkURL else { return nil }
            return try await MetadataSources.shared.picture(at: artwork.absoluteString)
        case .failed:
            throw .transport
        case .notFound, .denied:
            return nil
        }
    }

    /// Turns the Apple Music artwork source on, asking for permission the one
    /// time the toggle is flipped. Returns whether it is now usable.
    nonisolated func enableArtworkSource() async -> Bool {
        let granted = await requestAuthorizationIfNeeded()
        AppleMusicArtworkSetting.set(granted)
        return granted
    }

    /// Whether the person turned this source on and access was granted. One that is off has not answered anything, so it is
    /// left out of an attempt rather than heard as having nothing.
    nonisolated func isArtworkUsable() async -> Bool {
        guard AppleMusicArtworkSetting.isEnabled else { return false }
        return await MainActor.run { MusicAuthorization.currentStatus == .authorized }
    }
}

private nonisolated final class CachedSongMatch: NSObject {
    let match: MusicKitSongMatch
    init(match: MusicKitSongMatch) { self.match = match }
}

private nonisolated final class CachedAlbumMatch: NSObject {
    let match: MusicKitAlbumMatch
    init(match: MusicKitAlbumMatch) { self.match = match }
}
