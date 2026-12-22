import FlaccyCore
import Foundation

nonisolated struct AlbumEnrichmentValues: Sendable {
    let coverArtURL: String?
    let coverArtData: Data?
    let musicBrainzID: String?
    let year: String?
    let genre: String?

    static let empty = AlbumEnrichmentValues(coverArtURL: nil, coverArtData: nil, musicBrainzID: nil, year: nil, genre: nil)
}

nonisolated struct ArtistEnrichmentValues: Sendable {
    let bio: String?
    let imageURL: String?
    let musicBrainzID: String?

    static let empty = ArtistEnrichmentValues(bio: nil, imageURL: nil, musicBrainzID: nil)
}

/// Asks every source in turn about one album or artist, as one attempt.
nonisolated final class MetadataEnrichmentService: Sendable {

    static let shared = MetadataEnrichmentService()

    private let sources = MetadataSources.shared
    private let lastFM = JobLine(.lastFM)

    private init() {}

    /// Chases everything `resolved` does not already cover, returning the
    /// `(EnrichmentFields, EnrichmentFailure?)` pair `EnrichmentPolicy.apply`
    /// consumes together with the values the caller writes in its own single
    /// transaction. This service never touches the database. Nobody is asked
    /// about an album filed under the names that stand in for missing ones.
    func enrichAlbum(
        title: String,
        artist: String,
        resolved: EnrichmentFields
    ) async -> (fields: EnrichmentFields, failure: EnrichmentFailure?, values: AlbumEnrichmentValues) {
        guard CatalogMatch.Wanted(title: title, artist: artist) != nil else {
            return (fields: [], failure: .notFound, values: .empty)
        }

        var attempt = EnrichmentAttempt()
        var coverArtURL: String?
        var coverArtData: Data?
        var musicBrainzID: String?
        var release: MusicBrainzRelease?

        let isCoverMissing = !resolved.contains(.cover)
        var needsCover: Bool { isCoverMissing && coverArtData == nil }

        if isCoverMissing || !resolved.contains(.mbid) {
            let info = await attempt.ask {
                try await LastFMService.shared.classifiedAlbumInfo(artist: artist, album: title, in: lastFM)
            }
            coverArtURL = info?.imageURL
            musicBrainzID = info?.musicBrainzID
        }

        if needsCover, let coverArtURL {
            coverArtData = await attempt.ask { try await sources.picture(at: coverArtURL) }
        }

        if needsCover || musicBrainzID == nil || !resolved.isSuperset(of: [.year, .genre]) {
            release = await attempt.ask { try await sources.musicBrainzRelease(artist: artist, album: title) }
        }

        if needsCover, let group = release?.releaseGroupID {
            coverArtData = await attempt.ask { try await sources.coverArtArchive("release-group", group) }
        }
        if needsCover, let id = release?.id {
            coverArtData = await attempt.ask { try await sources.coverArtArchive("release", id) }
        }

        let artistNames = release?.artistNames ?? []
        if needsCover {
            coverArtData = await attempt.ask {
                try await sources.deezerCover(artist: artist, album: title, names: artistNames)
            }
        }
        if needsCover, await MusicKitService.shared.isArtworkUsable() {
            coverArtData = await attempt.ask {
                try await MusicKitService.shared.artworkForEnrichment(title: title, artist: artist, names: artistNames)
            }
        }

        let values = AlbumEnrichmentValues(
            coverArtURL: coverArtURL,
            coverArtData: coverArtData,
            musicBrainzID: musicBrainzID ?? release?.id,
            year: release?.year,
            genre: release?.genre
        )
        var fields: EnrichmentFields = []
        if values.coverArtData != nil { fields.insert(.cover) }
        if values.year != nil { fields.insert(.year) }
        if values.genre != nil { fields.insert(.genre) }
        if values.musicBrainzID != nil { fields.insert(.mbid) }
        return (fields: fields, failure: attempt.verdict(on: resolved.union(fields), scope: .album), values: values)
    }

    /// The artist entry point, split out so an artist is looked up once ever
    /// rather than once per album that happens to belong to them.
    func enrichArtist(
        name: String,
        resolved: EnrichmentFields
    ) async -> (fields: EnrichmentFields, failure: EnrichmentFailure?, values: ArtistEnrichmentValues) {
        guard CatalogMatch.isSomebody(name) else { return (fields: [], failure: .notFound, values: .empty) }

        var attempt = EnrichmentAttempt()
        let info = await attempt.ask { try await LastFMService.shared.classifiedArtistInfo(artist: name, in: lastFM) }
        let portrait = await attempt.ask { try await sources.deezerPortrait(name) }
        let photo = info?.imageURL.flatMap { $0.contains(EnrichmentPolicy.lastFMPlaceholderHash) ? nil : $0 }

        let values = ArtistEnrichmentValues(
            bio: info?.bio, imageURL: portrait ?? photo, musicBrainzID: info?.musicBrainzID
        )
        var fields: EnrichmentFields = []
        if values.bio != nil { fields.insert(.artistBio) }
        if values.imageURL != nil { fields.insert(.artistImage) }
        return (fields: fields, failure: attempt.verdict(on: resolved.union(fields), scope: .artist), values: values)
    }
}

private nonisolated extension EnrichmentAttempt {

    /// What `source` has, nil when it has nothing or did not hand it over. The
    /// error is untyped because a closure cannot yet infer the one it throws.
    mutating func ask<Value>(_ source: () async throws -> Value?) async -> Value? {
        do {
            return hear(.success(try await source()))
        } catch {
            return hear(.failure(error as? EnrichmentFailure ?? .transport))
        }
    }
}
