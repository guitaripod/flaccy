import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Finds the photos of a band's members, or of the bands a person plays in, by the MusicBrainz ids their profile
/// already names: Wikidata links the id to the person and the person to a photo on Wikimedia Commons. One query
/// answers a whole page. A name search would put a stranger's face on a little-known member, so a member Wikidata
/// has no photo of keeps their initials. Answers are kept on disk: a photo for thirty days, none for seven.
actor ArtistPortraitService {

    static let shared = ArtistPortraitService()

    /// How long after its last check an answer stays in the index.
    private static let forgottenAfter: TimeInterval = 180 * 86_400

    private struct Entry: Codable {
        var url: String?
        var checkedAt: Date
    }

    private var entries: [String: Entry]
    private var inFlight: [String: Task<PlatformImage?, Never>] = [:]

    private init() {
        entries = (try? Data(contentsOf: Self.indexURL)).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    /// The photo address of each of `mbids` Wikidata knows one for, asking once for those not known yet.
    func portraits(for mbids: [String]) async -> [String: URL] {
        let now = Date()
        let wanted = Set(mbids.map { $0.lowercased() })
        let stale = wanted.filter { mbid in
            guard let entry = entries[mbid] else { return true }
            let lifetime = entry.url == nil ? ArtistProfileLookup.missingLifetime : ArtistProfileLookup.foundLifetime
            return now.timeIntervalSince(entry.checkedAt) > lifetime
        }
        if let query = ArtistProfileLookup.portraitQuery(mbids: Array(stale)) {
            do {
                let found = ArtistProfileLookup.portraits(fromSparql: try await WikipediaClient().sparql(query))
                for mbid in stale { entries[mbid] = Entry(url: found[mbid], checkedAt: now) }
                entries = entries.filter { now.timeIntervalSince($0.value.checkedAt) < Self.forgottenAfter }
                save()
                MidgarLog.info("Member portraits: Wikidata has \(found.count) of \(stale.count)", category: .content)
            } catch {
                MidgarLog.info("Member portraits: Wikidata did not answer (\(error))", category: .content)
            }
        }
        var portraits: [String: URL] = [:]
        for mbid in wanted {
            if let address = entries[mbid]?.url, let url = URL(string: address) { portraits[mbid] = url }
        }
        return portraits
    }

    /// The photo at `url`, from the image cache when it has been seen before.
    func image(_ url: URL) async -> PlatformImage? {
        let key = "member-portrait|" + url.absoluteString
        if let cached = ImageCache.shared.image(forKey: key) { return cached }
        if let running = inFlight[key] { return await running.value }
        let task = Task<PlatformImage?, Never> {
            guard let data = try? await WikipediaClient().commonsFile(url), let image = PlatformImage(data: data) else { return nil }
            ImageCache.shared.store(image, forKey: key)
            return image
        }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil
        return image
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: Self.indexURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(entries).write(to: Self.indexURL, options: .atomic)
        } catch {
            MidgarLog.error("Member portraits could not be kept: \(error)", category: .content)
        }
    }

    private static var indexURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ArtistPortraits", isDirectory: true)
            .appendingPathComponent("index.json")
    }
}
