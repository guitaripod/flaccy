import FlaccyCore
import Foundation
import MidgarCore

/// Finds an artist's photo when no cache has it: at the address the library
/// holds, else in Apple Music's catalog, on Last.fm or on Deezer.
///
/// A miss is durable. The answer goes into `enrichmentState` under
/// `EnrichmentScope.artist`, so an artist nobody has a picture of is asked about
/// three times in total rather than at every look, and a failure that never
/// reached a source costs nothing.
nonisolated struct ArtistPhotoLookup: Sendable {

    typealias Answer = (fields: EnrichmentFields, failure: EnrichmentFailure?, values: ArtistEnrichmentValues)

    private let database: DatabaseManager
    private let appleMusic: @Sendable (String) async throws(EnrichmentFailure) -> Data?
    private let others: @Sendable (String, EnrichmentFields) async -> Answer

    /// Sources of its own let a test stand in for the services.
    init(
        database: DatabaseManager = .shared,
        appleMusic: @escaping @Sendable (String) async throws(EnrichmentFailure) -> Data? = { name throws(EnrichmentFailure) in
            try await MusicKitService.shared.fetchArtistImage(artist: name)
        },
        others: @escaping @Sendable (String, EnrichmentFields) async -> Answer = {
            await MetadataEnrichmentService.shared.enrichArtist(name: $0, resolved: $1)
        }
    ) {
        self.database = database
        self.appleMusic = appleMusic
        self.others = others
    }

    /// The photo of `artist`, nil when nobody has one or nobody can say now. An
    /// address that leads nowhere anymore is looked up as a missing photo, while
    /// one that did not answer says nothing about whether the photo is there.
    @concurrent
    func photo(of artist: String) async -> PlatformImage? {
        let key = EnrichmentKey.artist(artist)
        var record = (try? database.fetchEnrichmentRecord(scope: .artist, key: key)) ?? EnrichmentRecord(scope: .artist, key: key)

        if let address = try? database.fetchArtist(name: artist)?.imageURL {
            do {
                return try await photo(at: address)
            } catch {
                guard error == .notFound else { return nil }
                record.fields.remove(.artistImage)
            }
        }
        guard record.fields.contains(.artistImage) || EnrichmentPolicy.isDue(record, scope: .artist, now: Date()) else {
            MidgarLog.debug("Artist photo settled as missing for \(artist)", category: .content)
            return nil
        }
        return await lookUp(artist, record: record)
    }

    /// One attempt across every source, persisted as one attempt. Apple Music is
    /// asked first because its portraits are the best of the three, and it
    /// answers with bytes rather than an address, so a photo from there leaves
    /// nothing to write into `artists.imageURL`. When it could not say, the
    /// others having nothing does not settle the artist.
    private func lookUp(_ artist: String, record: EnrichmentRecord) async -> PlatformImage? {
        var record = record
        record.fields.remove(.artistImage)
        var image: PlatformImage?
        var isAppleMusicSilent = false
        do { image = ImageCache.shared.imageFromData(try await appleMusic(artist)) } catch { isAppleMusicSilent = error != .notFound }
        var (fields, failure, values) = await others(artist, record.fields)
        if isAppleMusicSilent, failure == .notFound { failure = .rateLimited }
        var isDead = false
        if image == nil, let address = values.imageURL {
            do { image = try await photo(at: address) } catch { isDead = error == .notFound }
        }
        if isDead {
            fields.remove(.artistImage)
            failure = .notFound
        }
        guard image != nil || failure != .transport else { return nil }

        if image != nil { fields.insert(.artistImage) }
        EnrichmentPolicy.apply(to: &record, scope: .artist, resolved: fields, failure: image == nil ? failure : nil, now: Date())
        do {
            try database.applyArtistEnrichment(
                name: artist, bio: values.bio, imageURL: failure == .notFound ? nil : values.imageURL,
                hasNoImage: failure == .notFound, musicBrainzID: values.musicBrainzID, record: record
            )
        } catch {
            MidgarLog.error("Artist photo state not saved: \(error.localizedDescription)", category: .database)
        }
        MidgarLog.debug("\(image == nil ? "No artist photo found" : "Artist photo resolved") for \(artist)", category: .content)
        return image
    }

    /// The photo at `address`, or why it is not to be had there.
    private func photo(at address: String) async throws(EnrichmentFailure) -> PlatformImage {
        guard !address.contains(EnrichmentPolicy.lastFMPlaceholderHash), let url = URL(string: address) else { throw .notFound }
        let data: Data, response: URLResponse
        do { (data, response) = try await ArtistImageClient().data(from: url) } catch { throw .unanswered(error) }
        if let failure = EnrichmentFailure(status: (response as? HTTPURLResponse)?.statusCode ?? 0) { throw failure }
        guard let image = ImageCache.shared.imageFromData(data) else { throw .notFound }
        return image
    }
}
