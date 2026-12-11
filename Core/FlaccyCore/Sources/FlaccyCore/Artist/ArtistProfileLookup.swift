import Foundation

/// How an artist page finds the MusicBrainz artist it is about and the Wikipedia article that tells their story.
/// A name alone is ambiguous (three bands are called Nirvana), so the page first asks for one of the artist's own
/// records and takes the artist MusicBrainz credits it to; only without a record does it search by name. Mirrors
/// `linux/shared/src/artist/lookup.rs`.
public enum ArtistProfileLookup {
    /// The lowest search score a name search accepts.
    public static let minimumArtistScore = 90
    /// The lowest score a release group must have for its credit to name the artist.
    public static let minimumReleaseGroupScore = 80
    /// How long a found profile is kept before it is asked for again.
    public static let foundLifetime: TimeInterval = 30 * 86_400
    /// How long MusicBrainz knowing nothing of an artist is believed.
    public static let missingLifetime: TimeInterval = 7 * 86_400
    /// How long a page waits to ask again after MusicBrainz or Wikipedia could not be reached.
    public static let failedLifetime: TimeInterval = 3_600

    public enum Outcome: String, Codable, Sendable {
        case found
        case missing
        case failed
    }

    /// Whether a stored answer is still good at `now`.
    public static func isFresh(_ outcome: Outcome, fetchedAt: Date, now: Date) -> Bool {
        let lifetime = switch outcome {
        case .found: foundLifetime
        case .missing: missingLifetime
        case .failed: failedLifetime
        }
        return now.timeIntervalSince(fetchedAt) < lifetime && now >= fetchedAt
    }

    /// The query for MusicBrainz's release-group search: the record's title by the artist, each searched as text.
    public static func releaseGroupQuery(artist: String, album: String) -> String {
        "releasegroup:(\(luceneEscaped(album))) AND artist:(\(luceneEscaped(artist)))"
    }

    /// The query for MusicBrainz's artist search: the name as one phrase.
    public static func artistQuery(_ name: String) -> String {
        "artist:\"\(name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\""
    }

    /// The artist a release-group search answer credits under `artist`'s name, from the first group that scores well.
    public static func mbid(fromReleaseGroups data: Data, artist: String) -> String? {
        guard let answer = try? JSONDecoder().decode(ReleaseGroupAnswer.self, from: data) else { return nil }
        let wanted = Genres.key(artist)
        guard !wanted.isEmpty else { return nil }
        for group in answer.releaseGroups ?? [] where (group.score ?? 0) >= minimumReleaseGroupScore {
            for credit in group.artistCredit ?? [] {
                guard let found = credit.artist, !found.id.isEmpty else { continue }
                if Genres.key(found.name) == wanted || credit.name.map(Genres.key) == wanted { return found.id }
            }
        }
        return nil
    }

    /// The best-scoring artist of a name search whose name or one of whose aliases is `artist`'s.
    public static func mbid(fromArtistSearch data: Data, artist: String) -> String? {
        guard let answer = try? JSONDecoder().decode(ArtistSearchAnswer.self, from: data) else { return nil }
        let wanted = Genres.key(artist)
        guard !wanted.isEmpty else { return nil }
        var best: (id: String, score: Int)?
        for candidate in answer.artists ?? [] {
            let score = candidate.score ?? 0
            guard score >= minimumArtistScore, !candidate.id.isEmpty else { continue }
            let names = [candidate.name] + (candidate.aliases ?? []).map(\.name)
            guard names.contains(where: { Genres.key($0) == wanted }) else { continue }
            if best.map({ score > $0.score }) ?? true { best = (candidate.id, score) }
        }
        return best?.id
    }

    /// The Wikipedia article Wikidata links for `item`, in the first of `languages` (Wikipedia codes such as "fi")
    /// that has one.
    public static func wikipediaArticle(fromSitelinks data: Data, item: String, languages: [String]) -> (language: String, title: String)? {
        guard let answer = try? JSONDecoder().decode(SitelinksAnswer.self, from: data),
              let links = answer.entities?[item]?.sitelinks else { return nil }
        for language in languages {
            if let title = links["\(language.replacingOccurrences(of: "-", with: "_"))wiki"]?.title, !title.isEmpty {
                return (language, title)
            }
        }
        return nil
    }

    /// The opening of a Wikipedia article from `action=query&prop=extracts&exintro&explaintext&formatversion=2`,
    /// in paragraphs, without the empty brackets the plain text leaves where pronunciations were.
    public static func wikipediaIntro(_ data: Data) -> String? {
        guard let answer = try? JSONDecoder().decode(ExtractAnswer.self, from: data),
              let page = answer.query?.pages?.first, page.missing != true, let extract = page.extract else { return nil }
        return cleanedIntro(extract)
    }

    public static func cleanedIntro(_ extract: String) -> String? {
        let paragraphs = extract.components(separatedBy: "\n").map { line in
            var text = line
            while let range = text.range(of: #"\s*\([\s,;:–-]*\)"#, options: .regularExpression) {
                text.removeSubrange(range)
            }
            while let range = text.range(of: #"\([\s,;:–-]+"#, options: .regularExpression) {
                text.replaceSubrange(range, with: "(")
            }
            text = text.replacingOccurrences(of: #"[ \t\x{00A0}]{2,}"#, with: " ", options: .regularExpression)
            return text.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
        let joined = paragraphs.joined(separator: "\n\n")
        return joined.isEmpty ? nil : joined
    }

    /// The width a member's portrait is fetched at from Wikimedia Commons.
    public static let portraitWidth = 400

    /// The Wikidata query for the photo (P18) of each artist whose MusicBrainz id (P434) is listed. Ids that are
    /// not MusicBrainz ids are left out, so nothing but an id ever reaches the query.
    public static func portraitQuery(mbids: [String]) -> String? {
        let valid = Array(Set(mbids.map { $0.lowercased() }.filter(isMBID))).sorted()
        guard !valid.isEmpty else { return nil }
        let values = valid.map { "\"\($0)\"" }.joined(separator: " ")
        return "SELECT ?mbid ?image WHERE { VALUES ?mbid { \(values) } ?item wdt:P434 ?mbid . ?item wdt:P18 ?image . }"
    }

    /// Each artist's first photo from a Wikidata query answer, as an https Commons address at `portraitWidth`.
    public static func portraits(fromSparql data: Data) -> [String: String] {
        guard let answer = try? JSONDecoder().decode(SparqlAnswer.self, from: data) else { return [:] }
        var portraits: [String: String] = [:]
        for binding in answer.results?.bindings ?? [] {
            guard let mbid = binding.mbid?.value.lowercased(), portraits[mbid] == nil,
                  let image = binding.image?.value, let url = commonsURL(image) else { continue }
            portraits[mbid] = url
        }
        return portraits
    }

    /// Wikidata's `http://commons.wikimedia.org/wiki/Special:FilePath/<file>` as an https address of a scaled copy.
    static func commonsURL(_ image: String) -> String? {
        let prefix = "commons.wikimedia.org/wiki/Special:FilePath/"
        guard let range = image.range(of: prefix), image.hasPrefix("http") else { return nil }
        let file = image[range.upperBound...]
        guard !file.isEmpty, !file.contains("?"), !file.contains("#") else { return nil }
        return "https://\(prefix)\(file)?width=\(portraitWidth)"
    }

    static func isMBID(_ text: String) -> Bool {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.map(\.count) == [8, 4, 4, 4, 12] else { return false }
        return text.allSatisfy { $0 == "-" || $0.isHexDigit }
    }

    struct SparqlAnswer: Decodable {
        var results: Results?

        struct Results: Decodable {
            var bindings: [Binding]?
        }

        struct Binding: Decodable {
            var mbid: Value?
            var image: Value?
        }

        struct Value: Decodable {
            var value: String
        }
    }

    static func luceneEscaped(_ text: String) -> String {
        let special: Set<Character> = ["+", "-", "&", "|", "!", "(", ")", "{", "}", "[", "]", "^", "\"", "~", "*", "?", ":", "\\", "/"]
        var escaped = ""
        for character in text {
            if special.contains(character) { escaped.append("\\") }
            escaped.append(character)
        }
        return escaped
    }

    struct ReleaseGroupAnswer: Decodable {
        var releaseGroups: [ReleaseGroup]?

        enum CodingKeys: String, CodingKey {
            case releaseGroups = "release-groups"
        }

        struct ReleaseGroup: Decodable {
            var score: Int?
            var artistCredit: [Credit]?

            enum CodingKeys: String, CodingKey {
                case score
                case artistCredit = "artist-credit"
            }
        }

        struct Credit: Decodable {
            var name: String?
            var artist: Named?
        }
    }

    struct Named: Decodable {
        var id: String
        var name: String
    }

    struct ArtistSearchAnswer: Decodable {
        var artists: [Candidate]?

        struct Candidate: Decodable {
            var id: String
            var name: String
            var score: Int?
            var aliases: [Alias]?
        }

        struct Alias: Decodable {
            var name: String
        }
    }

    struct SitelinksAnswer: Decodable {
        var entities: [String: Entity]?

        struct Entity: Decodable {
            var sitelinks: [String: Link]?
        }

        struct Link: Decodable {
            var title: String
        }
    }

    struct ExtractAnswer: Decodable {
        var query: Query?

        struct Query: Decodable {
            var pages: [Page]?
        }

        struct Page: Decodable {
            var extract: String?
            var missing: Bool?
        }
    }
}
