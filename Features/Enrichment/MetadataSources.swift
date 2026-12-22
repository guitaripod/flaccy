import FlaccyCore
import Foundation

/// An album or artist as Deezer lists it, with a picture of it.
nonisolated struct DeezerListing: Sendable, Equatable {
    let name: String
    let artist: String
    let picture: String
}

/// Where what an album's or an artist's files do not say is looked up: the release's year, genre and MusicBrainz id, a front
/// cover from the Cover Art Archive or Deezer, and an artist's photo from Deezer. None of these needs a key. Whether an
/// answer is the album or artist asked about is `CatalogMatch`'s to say.
///
/// Mirrors `Sources` in `linux/library/src/album_lookup.rs`.
actor MetadataSources {

    static let shared = MetadataSources()

    /// How many answers a search weighs before giving up on a match. The first is often a neighbour: a remix, a second
    /// volume, another band's record.
    private static let searchLimit = 10

    /// How many artists' other names are remembered at once.
    private static let maxNamedArtists = 500

    /// One of the sources: where it is and the line its requests wait in.
    nonisolated struct Source: Sendable {
        let address: String
        let line: any RequestLine

        init(_ address: String, _ line: RequestPacing) {
            self.address = address
            self.line = JobLine(line)
        }
    }

    private let client = MetadataEnrichmentClient()
    private let musicBrainz: MusicBrainzClient
    private let coverArtArchive: Source
    private let deezer: Source

    /// The servers of the pictures Last.fm and Deezer give the addresses of.
    private let pictures: Source

    /// What MusicBrainz said an artist is also called, since the albums of one artist are looked up one after another.
    private var named: [String: [String]] = [:]

    /// Sources at other addresses let a test stand in for the services.
    init(
        musicBrainz: Source = Source("https://musicbrainz.org", .musicBrainz),
        coverArtArchive: Source = Source("https://coverartarchive.org", .coverArtArchive),
        deezer: Source = Source("https://api.deezer.com", .deezer),
        pictures: Source = Source("", .pictures)
    ) {
        self.musicBrainz = MusicBrainzClient(address: musicBrainz.address, line: musicBrainz.line)
        self.coverArtArchive = coverArtArchive
        self.deezer = deezer
        self.pictures = pictures
    }

    /// The MusicBrainz release group that is `album` by `artist`, nil when it knows of none.
    func musicBrainzRelease(artist: String, album: String) async throws(EnrichmentFailure) -> MusicBrainzRelease? {
        guard let wanted = CatalogMatch.Wanted(title: album, artist: artist) else { return nil }
        let query = ArtistProfileLookup.releaseGroupQuery(artist: wanted.artist, album: album)
        return MusicBrainzReleaseGroups.parse(try await search("release-group", query), wanted: wanted)
    }

    /// Every name MusicBrainz has for `artist`; none when it does not know them.
    func artistNames(_ artist: String) async throws(EnrichmentFailure) -> [String] {
        let act = ArtistNames.act(artist)
        if let names = named[act] { return names }
        let names = MusicBrainzNames.found(in: try await search("artist", ArtistProfileLookup.artistQuery(act)), goingBy: act)
        if named.count >= Self.maxNamedArtists { named = [:] }
        named[act] = names
        return names
    }

    /// The answer among `found` that is `wanted`, read by `reads` as its title and its credit. When one has the title under
    /// another name, MusicBrainz is asked what else the artist is called before that is somebody else's.
    nonisolated func matching<Answer>(
        _ wanted: CatalogMatch.Wanted, among found: [Answer], reads: (Answer) -> (title: String, credit: String)?
    ) async throws(EnrichmentFailure) -> Answer? {
        if let best = wanted.best(found, reads: reads) { return best }
        guard !wanted.isKnownByOtherNames, wanted.isTitled(asOneOf: found.compactMap { reads($0)?.title }) else { return nil }
        return wanted.known(as: try await artistNames(wanted.artist)).best(found, reads: reads)
    }

    /// The first of `found`, each called what `name` says, that is `artist`. A catalogue's first answer is taken when it has
    /// their name; under another name it may still be them ("أم كلثوم" is "Umm Kulthum") or may be their neighbour, so
    /// MusicBrainz is asked what else they are called. Nobody is looked for under a name that stands in for a missing one.
    nonisolated func matching<Answer>(
        artist: String, among found: [Answer], name: (Answer) -> String
    ) async throws(EnrichmentFailure) -> Answer? {
        let act = ArtistNames.act(artist)
        guard CatalogMatch.isSomebody(act), let first = found.first else { return nil }
        if CatalogMatch.isSameArtist(act, name(first)) { return first }
        let names = [act] + (try await artistNames(act))
        return found.first { answer in names.contains { CatalogMatch.isSameArtist($0, name(answer)) } }
    }

    /// The Cover Art Archive's front cover of a MusicBrainz `release` or `release-group`, downsized to 500 pixels.
    func coverArtArchive(_ entity: String, _ mbid: String) async throws(EnrichmentFailure) -> Data {
        try await picture("/\(entity)/\(mbid)/front-500", from: coverArtArchive)
    }

    /// Deezer's cover for `album` by `artist`, who also goes by `names`: a broad catalogue for releases MusicBrainz and the
    /// Cover Art Archive do not have. Deezer is asked in plain words, because its `artist:"…" album:"…"` search misses
    /// records it has.
    func deezerCover(artist: String, album: String, names: [String]) async throws(EnrichmentFailure) -> Data? {
        guard let wanted = CatalogMatch.Wanted(title: album, artist: artist)?.known(as: names) else { return nil }
        for words in wanted.searches {
            let found = try await deezerListings("album", words)
            if let album = try await matching(wanted, among: found, reads: { ($0.name, $0.artist) }) {
                return try await picture(at: album.picture)
            }
        }
        return nil
    }

    /// The address of Deezer's photo of `artist`, a real portrait unlike Last.fm's star.
    func deezerPortrait(_ artist: String) async throws(EnrichmentFailure) -> String? {
        let act = ArtistNames.act(artist)
        guard CatalogMatch.isSomebody(act) else { return nil }
        return try await matching(artist: act, among: try await deezerListings("artist", act), name: \.name)?.picture
    }

    /// The picture at `address`.
    func picture(at address: String) async throws(EnrichmentFailure) -> Data {
        try await picture(address, from: pictures)
    }

    /// The picture `source` has at `path`; an empty answer is a miss.
    private func picture(_ path: String, from source: Source) async throws(EnrichmentFailure) -> Data {
        guard let url = URL(string: source.address + path) else { throw .notFound }
        let data = try await source.line.answer { try await client.data(from: url) }
        if data.isEmpty { throw .notFound }
        return data
    }

    /// What MusicBrainz's search of `entity` finds.
    private func search(_ entity: String, _ query: String) async throws(EnrichmentFailure) -> [String: Any] {
        try Self.object(try await musicBrainz.json("\(entity)/", [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "limit", value: "\(Self.searchLimit)"),
        ]))
    }

    /// Deezer's albums or artists for `words`, those with a picture.
    private func deezerListings(_ entity: String, _ words: String) async throws(EnrichmentFailure) -> [DeezerListing] {
        let items = [URLQueryItem(name: "q", value: words), URLQueryItem(name: "limit", value: "\(Self.searchLimit)")]
        guard let url = URL("\(deezer.address)/search/\(entity)", query: items) else { throw .notFound }
        let data = try await deezer.line.answer { try await client.data(from: url) } refusal: { data, status in
            EnrichmentFailure(status: status) ?? DeezerListing.refusal(in: data)
        }
        return (try Self.object(data)["data"] as? [[String: Any]] ?? []).compactMap(DeezerListing.init)
    }

    /// The object `data` holds. A body that is none is a login page or a broken answer, not a miss.
    private static func object(_ data: Data) throws(EnrichmentFailure) -> [String: Any] {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw .transport }
        return object
    }
}

private nonisolated extension DeezerListing {

    /// One album or artist of a search answer with its largest picture, nil without one. Deezer answers one it has no picture
    /// of with a blank placeholder whose address has an empty hash, which is no picture at all.
    init?(_ found: [String: Any]) {
        let picture = ["cover_xl", "cover_big", "picture_xl", "picture_big"].lazy.compactMap { found[$0] as? String }.first
        guard let picture, !picture.isEmpty, !picture.contains("/cover//"), !picture.contains("/artist//"),
              let name = found["title"] as? String ?? found["name"] as? String
        else { return nil }
        self.init(name: name, artist: (found["artist"] as? [String: Any])?["name"] as? String ?? "", picture: picture)
    }

    /// What the error in an answer that looks well says, which is how Deezer turns a question away: 4 is one request too many
    /// and 700 a busy service, and any other is about the question.
    static func refusal(in data: Data) -> EnrichmentFailure? {
        let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard let error = answer?["error"] as? [String: Any] else { return nil }
        return [nil, 4, 700].contains(error["code"] as? Int) ? .rateLimited : .notFound
    }
}
