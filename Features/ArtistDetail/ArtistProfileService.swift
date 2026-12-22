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
/// a found profile for thirty days, a miss for seven, a failure for an hour (`ArtistProfileLookup`). When nobody
/// answers, what was known before stands and is asked about again in an hour.
actor ArtistProfileService {

    static let shared = ArtistProfileService()

    /// How many of an artist's records the lookup asks about before it searches by name.
    private static let recordAttempts = 2

    /// How many answers a search weighs; MusicBrainz' first is often a namesake's.
    private static let searchLimit = URLQueryItem(name: "limit", value: "10")

    private let musicBrainz: MusicBrainzClient
    private let directory: URL
    private var inFlight: [String: Task<ArtistProfileRecord, Never>] = [:]

    /// Another MusicBrainz and another folder let a test stand in for the service.
    init(musicBrainz: MusicBrainzClient = .shared, directory: URL = DiskCaches.artistProfiles.url) {
        self.musicBrainz = musicBrainz
        self.directory = directory
    }

    /// The answer on disk for `artist` (or the MusicBrainz artist `mbid`), fresh or not, read without waiting.
    nonisolated func stored(artist: String, mbid: String?) -> ArtistProfileRecord? {
        read(fileURL(Self.key(artist: artist, mbid: mbid)))
    }

    /// The profile of `artist`, from disk while it is fresh, else asked for. `records` are titles of the artist's own
    /// records, the one with the most songs first. MusicBrainz has an entry for "Unknown Artist" too, which is nobody's.
    func profile(artist: String, mbid: String?, records: [String], now: Date = Date()) async -> ArtistProfileRecord {
        guard mbid != nil || CatalogMatch.isSomebody(artist) else { return ArtistProfileRecord(outcome: .missing, fetchedAt: now) }
        let key = Self.key(artist: artist, mbid: mbid)
        let language = Self.storyWiki.language
        let stored = read(fileURL(key))
        if let stored,
           ArtistProfileLookup.isFresh(stored.outcome, fetchedAt: stored.fetchedAt, now: now),
           stored.outcome != .found || (stored.storyLanguage == language && (stored.story == nil || stored.grokipediaChecked == true)) {
            return stored
        }
        if let running = inFlight[key] { return await running.value }
        let known = stored.flatMap { $0.outcome == .found ? $0 : nil }
        let task = Task.detached(priority: .utility) {
            await self.resolve(artist: artist, mbid: mbid, records: records, known: known, now: now)
        }
        inFlight[key] = task
        let record = await task.value
        inFlight[key] = nil
        write(record, to: fileURL(key))
        return record
    }

    /// The answer when MusicBrainz could not be asked: what was `known` before, which is asked about again in an hour.
    private nonisolated static func unanswered(known: ArtistProfileRecord?, now: Date) -> ArtistProfileRecord {
        guard var known else { return ArtistProfileRecord(outcome: .failed, fetchedAt: now) }
        known.fetchedAt = ArtistProfileLookup.foundUntilAnHour(from: now)
        known.storyLanguage = storyWiki.language
        return known
    }

    private nonisolated func resolve(
        artist: String, mbid: String?, records: [String], known: ArtistProfileRecord?, now: Date
    ) async -> ArtistProfileRecord {
        var failed = false
        var found = mbid
        if found == nil {
            for record in records.prefix(Self.recordAttempts) where found == nil {
                do {
                    let data = try await musicBrainz.json("release-group/", [
                        URLQueryItem(name: "query", value: ArtistProfileLookup.releaseGroupQuery(artist: artist, album: record)),
                        Self.searchLimit,
                    ])
                    found = ArtistProfileLookup.mbid(fromReleaseGroups: data, artist: artist)
                } catch {
                    failed = true
                }
            }
        }
        if found == nil {
            do {
                let data = try await musicBrainz.json("artist/", [
                    URLQueryItem(name: "query", value: ArtistProfileLookup.artistQuery(artist)),
                    Self.searchLimit,
                ])
                found = ArtistProfileLookup.mbid(fromArtistSearch: data, artist: artist)
            } catch {
                failed = true
            }
        }
        guard let found else {
            MidgarLog.info("Artist profile: MusicBrainz has no match for an artist (failed: \(failed))", category: .content)
            return failed ? Self.unanswered(known: known, now: now) : ArtistProfileRecord(outcome: .missing, fetchedAt: now)
        }
        let profile: ArtistProfile
        do {
            let data = try await musicBrainz.json("artist/\(found)", [
                URLQueryItem(name: "inc", value: "artist-rels+url-rels+genres")
            ])
            guard let decoded = ArtistProfile.decode(data) else {
                return ArtistProfileRecord(outcome: .missing, fetchedAt: now)
            }
            profile = decoded
        } catch {
            MidgarLog.error("Artist profile lookup failed: \(error)", category: .content)
            return Self.unanswered(known: known, now: now)
        }
        let wiki = Self.storyWiki
        var record = ArtistProfileRecord(
            outcome: .found, fetchedAt: now, profile: profile, storyLanguage: wiki.language, grokipediaChecked: true
        )
        do {
            record.story = try await Self.story(for: profile, wiki: wiki)
        } catch {
            MidgarLog.info("Artist story: Wikipedia did not answer (\(error))", category: .content)
            record.story = known?.story
            record.fetchedAt = ArtistProfileLookup.foundUntilAnHour(from: now)
        }
        return record
    }

    /// The Wikipedia article Wikidata links the artist to, in the app's language and else in English; nil when there is
    /// none.
    private nonisolated static func story(
        for profile: ArtistProfile, wiki: WikipediaWiki
    ) async throws(WikipediaClient.Failure) -> ArtistStory? {
        guard let item = profile.wikidata else { return nil }
        let client = WikipediaClient()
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
    }

    /// The Grokipedia page filed under the artist's English Wikipedia title, when Grokipedia answers that it has it.
    private nonisolated static func grokipediaPage(_ englishTitle: String?) async -> String? {
        guard let url = englishTitle.flatMap(Grokipedia.pageURL), await GrokipediaClient().hasPage(url) else { return nil }
        return url.absoluteString
    }

    private nonisolated static var storyWiki: WikipediaWiki {
        WikipediaWiki.forLocalization(Bundle.main.preferredLocalizations.first ?? "en")
    }

    /// Filed under the whole name, so what was once found for "Simon" is never shown as Simon & Garfunkel.
    private nonisolated static func key(artist: String, mbid: String?) -> String {
        if let mbid, !mbid.isEmpty { return "mbid:\(mbid)" }
        return "name:\(LibraryHygiene.normalize(artist))"
    }

    private nonisolated func fileURL(_ key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(digest).json")
    }

    private nonisolated func read(_ url: URL) -> ArtistProfileRecord? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        CacheFolder.markUsed(url)
        return try? JSONDecoder().decode(ArtistProfileRecord.self, from: data)
    }

    private nonisolated func write(_ record: ArtistProfileRecord, to url: URL) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(record).write(to: url, options: .atomic)
        } catch {
            MidgarLog.error("Artist profile could not be kept: \(error)", category: .content)
        }
    }
}
