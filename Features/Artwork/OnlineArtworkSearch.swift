import FlaccyCore
import Foundation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

nonisolated struct ArtworkCandidate: Sendable, Hashable, Identifiable {
    let id: String
    let source: String
    let title: String
    let artist: String
    let thumbnailURL: URL
    let fullURL: URL
    /// A smaller copy to load when the server does not have `fullURL`.
    var fallbackURL: URL?
    let score: Double
}

/// What the catalogs have said so far, best first.
nonisolated struct ArtworkFindings: Sendable {
    let candidates: [ArtworkCandidate]
    let everyCatalogAnswered: Bool
    /// Not one catalog could be asked: the person is offline rather than out of luck.
    let isUnreachable: Bool
}

/// The small picture of a candidate and what tells it from other pictures.
nonisolated struct ArtworkThumbnail: Sendable {
    let image: PlatformImage
    let print: CoverFingerprint
}

/// Finds higher-resolution covers for a release from the three catalogs that
/// serve square artwork without a key. Results are scored on how closely the
/// catalog's title and artist match the release so the right cover leads.
/// Mirrors `linux/src/artwork_search.rs`.
nonisolated enum OnlineArtworkSearch {

    static let maximumBodyBytes = 25 * 1024 * 1024

    /// What an exact title is worth over one that only matches without its edition.
    private static let exactTitleBonus = 0.05
    private static let thumbnailPixels: CGFloat = 360

    private static let fetcher = BoundedHTTPSFetcher(maximumBytes: maximumBodyBytes)

    /// What the search field starts with: the artist and the title, without its edition and without a credit no catalog
    /// could match.
    static func defaultQuery(title: String, artist: String) -> String {
        "\(creditedArtist(artist)) \(CoverSearch.catalogTitle(title))".trimmingCharacters(in: .whitespaces)
    }

    /// Asks every catalog at once and says what they have found each time one more has answered; MusicBrainz is often
    /// several seconds behind the other two. While `query` is still the default the catalogs are asked field by field, and
    /// once it has been edited they are asked for exactly those words.
    static func findings(query: String, title: String, artist: String) -> AsyncStream<ArtworkFindings> {
        let credit = creditedArtist(artist)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = trimmed == defaultQuery(title: title, artist: artist) ? nil : trimmed
        let catalogs: [@Sendable () async -> [ArtworkCandidate]?] = [
            { await appleCandidates(term: trimmed, title: title, artist: credit) },
            { await deezerCandidates(words: words, title: title, artist: credit) },
            { await coverArchiveCandidates(words: words, title: title, artist: credit) },
        ]
        return AsyncStream { continuation in
            let search = Task {
                await withTaskGroup(of: (Int, [ArtworkCandidate]?).self) { group in
                    for (catalog, ask) in catalogs.enumerated() { group.addTask { (catalog, await ask()) } }
                    var found = [[ArtworkCandidate]](repeating: [], count: catalogs.count)
                    var (answered, failed) = (0, 0)
                    for await (catalog, answer) in group {
                        answered += 1
                        if let answer { found[catalog] = answer } else { failed += 1 }
                        let everyCatalogAnswered = answered == catalogs.count
                        continuation.yield(ArtworkFindings(
                            candidates: rank(found, words: words, everyCatalogAnswered: everyCatalogAnswered),
                            everyCatalogAnswered: everyCatalogAnswered,
                            isUnreachable: failed == catalogs.count
                        ))
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in search.cancel() }
        }
    }

    /// A candidate's cover at its largest, or the smaller copy when the server does not have that one.
    static func download(_ candidate: ArtworkCandidate) async throws -> PlatformImage {
        do {
            return try await download(candidate.fullURL)
        } catch let failure as BoundedHTTPSFetcher.Failure {
            guard let fallback = candidate.fallbackURL else { throw failure }
            return try await download(fallback)
        }
    }

    static func download(_ url: URL) async throws -> PlatformImage {
        let data = try await fetcher.fetch(url)
        guard let image = AlbumArtworkCache.decode(data, maxPixelSize: AlbumArtworkEditor.maximumSourcePixels)
        else { throw URLError(.cannotDecodeContentData) }
        return image
    }

    /// The raw bytes of a picture from an address a person pasted or dragged
    /// in, under the same HTTPS-only, time and size limits as the catalogs.
    static func fetchData(from url: URL) async throws -> Data {
        try await fetcher.fetch(url)
    }

    static func thumbnail(_ url: URL) async throws -> ArtworkThumbnail {
        let data = try await fetcher.fetch(url)
        guard let image = AlbumArtworkCache.decode(data, maxPixelSize: thumbnailPixels),
              let print = image.cgImage.flatMap(fingerprint)
        else { throw URLError(.cannotDecodeContentData) }
        return ArtworkThumbnail(image: image, print: print)
    }

    static func fingerprint(_ image: CGImage) -> CoverFingerprint? {
        let side = CoverFingerprint.side
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard isDrawn else { return nil }
        return CoverFingerprint(rgb: pixels.enumerated().filter { $0.offset % 4 != 3 }.map(\.element))
    }

    /// Merges the catalogs' answers, one list for each in its own order, as `CoverSearch.shown` puts them. No picture is
    /// listed twice. `words` is what the person typed, nil for the search the album itself makes.
    static func rank(
        _ catalogs: [[ArtworkCandidate]], words: String?, everyCatalogAnswered: Bool
    ) -> [ArtworkCandidate] {
        var (seenURLs, seenIDs) = (Set<URL>(), Set<String>())
        var answers = [CoverSearch.Answer](), candidates = [ArtworkCandidate]()
        for (catalog, list) in catalogs.enumerated() {
            for (place, candidate) in list.enumerated() {
                let isNewPicture = seenURLs.insert(candidate.fullURL).inserted
                guard seenIDs.insert(candidate.id).inserted, isNewPicture else { continue }
                candidates.append(candidate)
                answers.append(CoverSearch.Answer(
                    catalog: catalog, place: place, title: candidate.title, artist: candidate.artist, score: candidate.score
                ))
            }
        }
        return CoverSearch.shown(answers, words: words, everyCatalogAnswered: everyCatalogAnswered).map { candidates[$0] }
    }

    private static func creditedArtist(_ artist: String) -> String {
        artist.caseInsensitiveCompare("Various Artists") == .orderedSame ? "" : artist
    }

    private static func appleCandidates(term: String, title: String, artist: String) async -> [ArtworkCandidate]? {
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "album"),
            URLQueryItem(name: "limit", value: "20"),
        ]
        guard let url = components?.url, let data = try? await fetcher.fetch(url) else { return nil }
        return appleCandidates(from: data, title: title, artist: artist)
    }

    /// Deezer finds nothing by title and credit when it spells either another way, and then answers the same words put
    /// freely.
    private static func deezerCandidates(words: String?, title: String, artist: String) async -> [ArtworkCandidate]? {
        let free = words ?? defaultQuery(title: title, artist: artist)
        let fielded = artist.isEmpty ? free : "artist:\"\(artist)\" album:\"\(CoverSearch.catalogTitle(title))\""
        let found = await deezerAnswers(query: words ?? fielded, title: title, artist: artist)
        guard words == nil, fielded != free, found?.isEmpty == true else { return found }
        return await deezerAnswers(query: free, title: title, artist: artist)
    }

    private static func deezerAnswers(query: String, title: String, artist: String) async -> [ArtworkCandidate]? {
        var components = URLComponents(string: "https://api.deezer.com/search/album")
        components?.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "limit", value: "12")]
        guard let url = components?.url, let data = try? await fetcher.fetch(url) else { return nil }
        return deezerCandidates(from: data, title: title, artist: artist)
    }

    private static func coverArchiveCandidates(words: String?, title: String, artist: String) async -> [ArtworkCandidate]? {
        let query = words.map(escapedLucene) ?? musicBrainzQuery(title: CoverSearch.catalogTitle(title), artist: artist)
        let items = [URLQueryItem(name: "query", value: query), URLQueryItem(name: "limit", value: "8")]
        guard let data = try? await MusicBrainzClient.shared.json("release-group/", items) else { return nil }
        return coverArchiveCandidates(from: data, title: title, artist: artist)
    }

    /// The release-group search as MusicBrainz's Lucene syntax wants it, with
    /// the quote and escape characters in the names neutralised.
    static func musicBrainzQuery(title: String, artist: String) -> String {
        let group = "releasegroup:\"\(escapedQuoted(title))\""
        guard !artist.isEmpty else { return group }
        return "\(group) AND artist:\"\(escapedQuoted(artist))\""
    }

    private static func escapedQuoted(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func escapedLucene(_ value: String) -> String {
        let special = Set("+-&|!(){}[]^\"~*?:\\/")
        return value.map { special.contains($0) ? "\\\($0)" : String($0) }.joined()
    }

    static func appleCandidates(from data: Data, title: String, artist: String) -> [ArtworkCandidate] {
        guard let response = try? JSONDecoder().decode(AppleResponse.self, from: data) else { return [] }
        return response.results.compactMap { item in
            guard let small = item.artworkUrl100,
                  let thumbnail = URL(string: small.replacingOccurrences(of: "100x100bb", with: "360x360bb")),
                  let full = URL(string: small.replacingOccurrences(of: "100x100bb", with: "3000x3000bb"))
            else { return nil }
            return ArtworkCandidate(
                id: "apple-\(item.collectionId ?? 0)",
                source: "Apple Music",
                title: item.collectionName ?? "",
                artist: item.artistName ?? "",
                thumbnailURL: thumbnail,
                fullURL: full,
                score: score(candidateTitle: item.collectionName ?? "", candidateArtist: item.artistName ?? "", title: title, artist: artist)
            )
        }
    }

    /// Deezer lists its covers at 1000 pixels, and its picture server holds the same file at up to 1900.
    private static func largestDeezerCover(_ listed: URL) -> URL? {
        let address = listed.absoluteString
        let larger = address.replacingOccurrences(of: "/1000x1000-000000-80-0-0.", with: "/1900x1900-000000-90-0-0.")
        return larger == address ? nil : URL(string: larger)
    }

    static func deezerCandidates(from data: Data, title: String, artist: String) -> [ArtworkCandidate] {
        guard let response = try? JSONDecoder().decode(DeezerResponse.self, from: data) else { return [] }
        return response.data.compactMap { item in
            guard let thumbnail = item.cover_medium.flatMap(URL.init(string:)),
                  let full = (item.cover_xl ?? item.cover_big).flatMap(URL.init(string:))
            else { return nil }
            let larger = largestDeezerCover(full)
            return ArtworkCandidate(
                id: "deezer-\(item.id)",
                source: "Deezer",
                title: item.title,
                artist: item.artist?.name ?? "",
                thumbnailURL: thumbnail,
                fullURL: larger ?? full,
                fallbackURL: larger == nil ? nil : full,
                score: score(candidateTitle: item.title, candidateArtist: item.artist?.name ?? "", title: title, artist: artist)
            )
        }
    }

    /// Many release groups have no front cover, so their thumbnails 404 and the
    /// shelf leaves them out. An old upload may lack the 1200-pixel copy, never the original.
    static func coverArchiveCandidates(from data: Data, title: String, artist: String) -> [ArtworkCandidate] {
        guard let response = try? JSONDecoder().decode(MusicBrainzResponse.self, from: data) else { return [] }
        return response.releaseGroups.compactMap { group in
            guard let thumbnail = URL(string: "https://coverartarchive.org/release-group/\(group.id)/front-250"),
                  let full = URL(string: "https://coverartarchive.org/release-group/\(group.id)/front-1200")
            else { return nil }
            let credit = group.credit
            return ArtworkCandidate(
                id: "caa-\(group.id)",
                source: "Cover Art Archive",
                title: group.title,
                artist: credit,
                thumbnailURL: thumbnail,
                fullURL: full,
                fallbackURL: URL(string: "https://coverartarchive.org/release-group/\(group.id)/front"),
                score: score(candidateTitle: group.title, candidateArtist: credit, title: title, artist: artist)
            )
        }
    }

    /// Title carries most of the weight; an exact edition-folded title match is
    /// worth far more than a substring, and the artist breaks ties between
    /// different records that share a name. The same edition leads the others.
    static func score(candidateTitle: String, candidateArtist: String, title: String, artist: String) -> Double {
        let wanted = LibraryHygiene.albumBaseTitle(title)
        let found = LibraryHygiene.albumBaseTitle(candidateTitle)
        var titleScore = 0.0
        if wanted == found {
            titleScore = 0.7
        } else if !wanted.isEmpty, !found.isEmpty, found.contains(wanted) || wanted.contains(found) {
            titleScore = 0.4
        }
        let isExact = !wanted.isEmpty && candidateTitle.trimmingCharacters(in: .whitespaces).lowercased()
            == title.trimmingCharacters(in: .whitespaces).lowercased()
        let artistScore: Double
        if artist.isEmpty {
            artistScore = 0.15
        } else {
            artistScore = LibraryHygiene.artistKey(candidateArtist) == LibraryHygiene.artistKey(artist) ? 0.3 : 0
        }
        return titleScore + artistScore + (isExact ? exactTitleBonus : 0)
    }

    private struct AppleResponse: Decodable {
        struct Item: Decodable {
            let collectionId: Int?
            let collectionName: String?
            let artistName: String?
            let artworkUrl100: String?
        }
        let results: [Item]
    }

    private struct DeezerResponse: Decodable {
        struct Artist: Decodable { let name: String }
        struct Item: Decodable {
            let id: Int
            let title: String
            let artist: Artist?
            let cover_medium: String?
            let cover_big: String?
            let cover_xl: String?
        }
        let data: [Item]
    }

    private struct MusicBrainzResponse: Decodable {
        struct Credit: Decodable {
            let name: String?
            let joinphrase: String?
            let artist: Artist?
            struct Artist: Decodable { let name: String? }
        }
        struct Group: Decodable {
            let id: String
            let title: String
            let artistCredit: [Credit]?

            enum CodingKeys: String, CodingKey {
                case id, title
                case artistCredit = "artist-credit"
            }

            var credit: String {
                (artistCredit ?? []).map { ($0.name ?? $0.artist?.name ?? "") + ($0.joinphrase ?? "") }.joined()
            }
        }
        let releaseGroups: [Group]

        enum CodingKeys: String, CodingKey {
            case releaseGroups = "release-groups"
        }
    }
}
