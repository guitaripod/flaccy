import CryptoKit
import FlaccyCore
import Foundation
import MidgarCore

/// The opening of a Wikipedia article about an artist, in the language it was found in, and the Grokipedia
/// page about them when Grokipedia has one.
nonisolated struct ArtistStory: Codable, Sendable, Hashable {
    let text: String
    let language: String
    let url: String
    var grokipedia: String?
}

/// What an artist page knows from MusicBrainz and Wikipedia, and when it asked.
nonisolated struct ArtistProfileRecord: Codable, Sendable {
    var outcome: ArtistProfileLookup.Outcome
    var fetchedAt: Date
    var profile: ArtistProfile?
    var story: ArtistStory?
    /// The Wikipedia language the story was looked for in, so a change of the app's language asks again.
    var storyLanguage: String?
    /// Whether Grokipedia was asked about the story's artist, so a record kept from before Flaccy linked to
    /// Grokipedia asks again.
    var grokipediaChecked: Bool?
}

/// Finds an artist on MusicBrainz (through one of their records first, by name only without one), reads their
/// profile and the opening of their Wikipedia article in the app's language, and keeps the answer on disk:
/// a found profile for thirty days, a miss for seven, a failure for an hour (`ArtistProfileLookup`).
actor ArtistProfileService {

    static let shared = ArtistProfileService()

    /// How many of an artist's records the lookup asks about before it searches by name.
    private static let recordAttempts = 2

    private var inFlight: [String: Task<ArtistProfileRecord, Never>] = [:]

    /// The answer on disk for `artist` (or the MusicBrainz artist `mbid`), fresh or not, read without waiting.
    nonisolated func stored(artist: String, mbid: String?) -> ArtistProfileRecord? {
        Self.read(Self.fileURL(Self.key(artist: artist, mbid: mbid)))
    }

    /// The profile of `artist`, from disk while it is fresh, else asked for. `records` are titles of the artist's own
    /// records, the one with the most songs first.
    func profile(artist: String, mbid: String?, records: [String]) async -> ArtistProfileRecord {
        let key = Self.key(artist: artist, mbid: mbid)
        let language = Self.storyWiki.language
        if let stored = Self.read(Self.fileURL(key)),
           ArtistProfileLookup.isFresh(stored.outcome, fetchedAt: stored.fetchedAt, now: Date()),
           stored.outcome != .found || (stored.storyLanguage == language && (stored.story == nil || stored.grokipediaChecked == true)) {
            return stored
        }
        if let running = inFlight[key] { return await running.value }
        let task = Task.detached(priority: .utility) {
            await Self.resolve(artist: artist, mbid: mbid, records: records)
        }
        inFlight[key] = task
        let record = await task.value
        inFlight[key] = nil
        Self.write(record, to: Self.fileURL(key))
        return record
    }

    private static func resolve(artist: String, mbid: String?, records: [String]) async -> ArtistProfileRecord {
        var failed = false
        var found = mbid
        if found == nil {
            for record in records.prefix(recordAttempts) where found == nil {
                do {
                    let data = try await MusicBrainzClient.shared.json("release-group/", [
                        URLQueryItem(name: "query", value: ArtistProfileLookup.releaseGroupQuery(artist: artist, album: record)),
                        URLQueryItem(name: "limit", value: "5"),
                    ])
                    found = ArtistProfileLookup.mbid(fromReleaseGroups: data, artist: artist)
                } catch {
                    failed = true
                }
            }
        }
        if found == nil {
            do {
                let data = try await MusicBrainzClient.shared.json("artist/", [
                    URLQueryItem(name: "query", value: ArtistProfileLookup.artistQuery(artist)),
                    URLQueryItem(name: "limit", value: "5"),
                ])
                found = ArtistProfileLookup.mbid(fromArtistSearch: data, artist: artist)
            } catch {
                failed = true
            }
        }
        guard let found else {
            MidgarLog.info("Artist profile: MusicBrainz has no match for an artist (failed: \(failed))", category: .content)
            return ArtistProfileRecord(outcome: failed ? .failed : .missing, fetchedAt: Date())
        }
        let profile: ArtistProfile
        do {
            let data = try await MusicBrainzClient.shared.json("artist/\(found)", [
                URLQueryItem(name: "inc", value: "artist-rels+url-rels+genres")
            ])
            guard let decoded = ArtistProfile.decode(data) else {
                return ArtistProfileRecord(outcome: .missing, fetchedAt: Date())
            }
            profile = decoded
        } catch {
            MidgarLog.error("Artist profile lookup failed: \(error)", category: .content)
            return ArtistProfileRecord(outcome: .failed, fetchedAt: Date())
        }
        let wiki = storyWiki
        let story = await story(for: profile, wiki: wiki)
        return ArtistProfileRecord(
            outcome: .found, fetchedAt: Date(), profile: profile, story: story, storyLanguage: wiki.language, grokipediaChecked: true
        )
    }

    /// The Wikipedia article Wikidata links the artist to, in the app's language and else in English.
    private static func story(for profile: ArtistProfile, wiki: WikipediaWiki) async -> ArtistStory? {
        guard let item = profile.wikidata else { return nil }
        let client = WikipediaClient()
        do {
            let sitelinks = try await client.sitelinks(item)
            let languages = wiki.language == "en" ? ["en"] : [wiki.language, "en"]
            guard let article = ArtistProfileLookup.wikipediaArticle(fromSitelinks: sitelinks, item: item, languages: languages) else {
                return nil
            }
            let articleWiki = article.language == wiki.language ? wiki : WikipediaWiki(language: article.language, variant: nil)
            guard let page = try await client.article(article.title, wiki: articleWiki, introOnly: true),
                  let text = ArtistProfileLookup.cleanedIntro(page.extract) else { return nil }
            let english = ArtistProfileLookup.wikipediaArticle(fromSitelinks: sitelinks, item: item, languages: ["en"])
            return ArtistStory(text: text, language: article.language, url: page.url, grokipedia: await grokipediaPage(english?.title))
        } catch {
            MidgarLog.info("Artist story: Wikipedia did not answer (\(error))", category: .content)
            return nil
        }
    }

    /// The Grokipedia page filed under the artist's English Wikipedia title, when Grokipedia answers that it has it.
    private static func grokipediaPage(_ englishTitle: String?) async -> String? {
        guard let url = englishTitle.flatMap(Grokipedia.pageURL), await GrokipediaClient().hasPage(url) else { return nil }
        return url.absoluteString
    }

    private static var storyWiki: WikipediaWiki {
        WikipediaWiki.forLocalization(Bundle.main.preferredLocalizations.first ?? "en")
    }

    /// Filed under the whole name, so what was once found for "Simon" is never shown as Simon & Garfunkel.
    private static func key(artist: String, mbid: String?) -> String {
        if let mbid, !mbid.isEmpty { return "mbid:\(mbid)" }
        return "name:\(LibraryHygiene.normalize(artist))"
    }

    private static var directory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ArtistProfiles", isDirectory: true)
    }

    private static func fileURL(_ key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(digest).json")
    }

    private static func read(_ url: URL) -> ArtistProfileRecord? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ArtistProfileRecord.self, from: data)
    }

    private static func write(_ record: ArtistProfileRecord, to url: URL) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(record).write(to: url, options: .atomic)
        } catch {
            MidgarLog.error("Artist profile could not be kept: \(error)", category: .content)
        }
    }
}
