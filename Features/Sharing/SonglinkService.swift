import Foundation
import MidgarCore

nonisolated struct PlatformLink: Sendable, Hashable {
    let key: String
    let displayName: String
    let url: URL
    let iconName: String
    let tintColorHex: UInt

    static func == (lhs: PlatformLink, rhs: PlatformLink) -> Bool {
        lhs.key == rhs.key
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(key)
    }
}

nonisolated struct SonglinkResult: Sendable {
    let pageURL: URL
    let platformLinks: [PlatformLink]
    let title: String
    let artist: String
}

/// How one Songlink lookup ended. `noMatch` means the catalog or the page
/// answered and has nothing for the item; `unreachable` means no answer came
/// back (offline, timeout, throttled or a failing page); `needsAppleMusicAccess`
/// means the Apple Music permission that resolves the item was refused.
nonisolated enum SonglinkOutcome: Sendable {
    case found(SonglinkResult)
    case noMatch
    case unreachable
    case needsAppleMusicAccess

    var result: SonglinkResult? {
        if case .found(let result) = self { return result }
        return nil
    }

    /// The toast that says why a lookup for `title` produced no links, or nil
    /// when it produced some.
    func failureMessage(title: String) -> String? {
        switch self {
        case .found:
            nil
        case .noMatch:
            String(localized: "flaccy.link has no streaming links for \u{201C}\(title)\u{201D}.")
        case .unreachable:
            String(localized: "Couldn’t reach flaccy.link. Check your connection and try again.")
        case .needsAppleMusicAccess:
            String(localized: "Allow Apple Music access for Flaccy to find links for \u{201C}\(title)\u{201D}.")
        }
    }
}

final class SonglinkService {

    static let shared = SonglinkService()

    private let client = SonglinkClient()
    private let throttle = SonglinkThrottle()
    /// `NSCache` does its own locking, so the result cache is safe to use from the nonisolated lookups.
    private nonisolated(unsafe) let cache = NSCache<NSString, CachedResult>()

    nonisolated static let knownPlatforms: [String: (displayName: String, iconName: String, tintColorHex: UInt, order: Int)] = [
        "spotify": ("Spotify", "waveform", 0x1DB954, 0),
        "appleMusic": ("Apple Music", "music.note", 0xFC3C44, 1),
        "youtubeMusic": ("YouTube Music", "play.rectangle.fill", 0xFF0000, 2),
        "youtube": ("YouTube", "play.rectangle", 0xFF0000, 3),
        "tidal": ("Tidal", "waveform.circle", 0x000000, 4),
        "amazonMusic": ("Amazon Music", "headphones", 0x25D1DA, 5),
        "deezer": ("Deezer", "beats.headphones", 0xA238FF, 6),
        "soundcloud": ("SoundCloud", "cloud", 0xFF5500, 7),
        "pandora": ("Pandora", "radio", 0x224099, 8),
        "napster": ("Napster", "opticaldisc", 0x0168DA, 9),
        "audiomack": ("Audiomack", "waveform.badge.plus", 0xFFA500, 10),
        "anghami": ("Anghami", "music.mic", 0x6200EA, 11),
        "boomplay": ("Boomplay", "music.note.tv", 0xE44C4B, 12),
        "itunes": ("iTunes", "music.note.house", 0xFC3C44, 13),
        "yandex": ("Yandex Music", "globe", 0xFFCC00, 14),
        "spinrilla": ("Spinrilla", "dot.radiowaves.right", 0x1A1A2E, 15),
        "audius": ("Audius", "waveform.path", 0xCC0FE0, 16),
        "line": ("LINE Music", "ellipsis.bubble", 0x06C755, 17),
    ]

    private init() {
        cache.countLimit = 100
    }

    /// The rows a flaccy.link entity names, in the shared order and with the
    /// shared names and tints, so an opened page looks like a shared one.
    nonisolated static func platformLinks(from links: [FlaccyLinkEntity.EntityLink]) -> [PlatformLink] {
        links.compactMap { link in
            guard let known = knownPlatforms[link.key], let url = URL(string: link.url) else { return nil }
            return PlatformLink(
                key: link.key,
                displayName: known.displayName,
                url: url,
                iconName: known.iconName,
                tintColorHex: known.tintColorHex
            )
        }
        .sorted { (knownPlatforms[$0.key]?.order ?? 100) < (knownPlatforms[$1.key]?.order ?? 100) }
    }

    nonisolated func lookup(title: String, artist: String) async -> SonglinkOutcome {
        let cacheKey = "song|\(artist.lowercased())|\(title.lowercased())" as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return .found(cached.result)
        }

        let songMatch: MusicKitSongMatch
        switch await MusicKitService.shared.lookupSong(title: title, artist: artist) {
        case .found(let match):
            songMatch = match
        case .notFound:
            MidgarLog.debug("Songlink: no Apple Music match for \(artist) - \(title)", category: .content)
            return .noMatch
        case .failed:
            return .unreachable
        case .denied:
            return .needsAppleMusicAccess
        }

        guard !Task.isCancelled else { return .unreachable }
        await throttle.wait()
        guard !Task.isCancelled else { return .unreachable }

        let outcome = await fetchSonglink(url: songMatch.appleMusicURL, title: title, artist: artist)
        if let result = outcome.result {
            cache.setObject(CachedResult(result: result), forKey: cacheKey)
        }
        return outcome
    }

    nonisolated func lookupAlbum(title: String, artist: String) async -> SonglinkOutcome {
        let cacheKey = "album|\(artist.lowercased())|\(title.lowercased())" as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return .found(cached.result)
        }

        let albumMatch: MusicKitAlbumMatch
        switch await MusicKitService.shared.lookupAlbum(title: title, artist: artist) {
        case .found(let match):
            albumMatch = match
        case .notFound:
            MidgarLog.debug("Songlink: no Apple Music album match for \(artist) - \(title)", category: .content)
            return .noMatch
        case .failed:
            return .unreachable
        case .denied:
            return .needsAppleMusicAccess
        }

        await throttle.wait()

        let outcome = await fetchSonglink(url: albumMatch.appleMusicURL, title: title, artist: artist)
        if let result = outcome.result {
            cache.setObject(CachedResult(result: result), forKey: cacheKey)
        }
        return outcome
    }

    /// Odesli retired its public API (every call now answers 401
    /// `PUBLIC_API_ACCESS_DEPRECATED`), so the song.link page itself is the
    /// source: `song.link/i/<iTunes id>` and `album.link/i/<collection id>`
    /// resolve directly, and the page embeds its platform links as Next.js
    /// data. A page that cannot be parsed still yields the shared flaccy.link page.
    nonisolated private func fetchSonglink(url: URL, title: String, artist: String) async -> SonglinkOutcome {
        guard let pageURL = SonglinkPage.pageURL(forAppleMusic: url) else {
            MidgarLog.notice("Songlink: no iTunes id in \(url.absoluteString)", category: .content)
            return .noMatch
        }
        var request = URLRequest(url: pageURL)
        request.setValue("Mozilla/5.0 (compatible; Flaccy)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await client.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .unreachable }
            if http.statusCode == 429 {
                MidgarLog.notice("Songlink rate limited", category: .content)
                return .unreachable
            }
            guard http.statusCode == 200 else {
                MidgarLog.notice("Songlink page returned \(http.statusCode)", category: .content)
                return http.statusCode == 404 ? .noMatch : .unreachable
            }
            let parsed = SonglinkPage.parse(html: String(decoding: data, as: UTF8.self))
            let links = parsed.links.map { platformLink(key: $0.platform, url: $0.url) }
                .sorted { a, b in
                    (Self.knownPlatforms[a.key]?.order ?? 100) < (Self.knownPlatforms[b.key]?.order ?? 100)
                }
            return .found(SonglinkResult(
                pageURL: SonglinkPage.flaccyLinkURL(forAppleMusic: url) ?? pageURL,
                platformLinks: links,
                title: parsed.title ?? title,
                artist: parsed.artist ?? artist
            ))
        } catch {
            MidgarLog.error("Songlink fetch failed: \(error.localizedDescription)", category: .content)
            return .unreachable
        }
    }

    nonisolated private func platformLink(key: String, url: URL) -> PlatformLink {
        if let known = Self.knownPlatforms[key] {
            return PlatformLink(
                key: key, displayName: known.displayName, url: url,
                iconName: known.iconName, tintColorHex: known.tintColorHex
            )
        }
        let displayName = key
            .replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
            .localizedCapitalized
        return PlatformLink(key: key, displayName: displayName, url: url, iconName: "link", tintColorHex: 0x8E8E93)
    }
}

/// The song.link page contract, mirrored in Rust as `linux/src/songlink.rs`:
/// the platform links live in the page's `__NEXT_DATA__` under
/// `pageData.sections[].links[]`, and the link Flaccy shares is its own
/// flaccy.link page, derived from the iTunes id like the song.link page.
nonisolated enum SonglinkPage {

    struct Link: Sendable, Equatable {
        let platform: String
        let url: URL
    }

    struct Parsed: Sendable {
        let title: String?
        let artist: String?
        let links: [Link]
    }

    /// An Apple Music URL's iTunes id: a song URL carries the track id as `?i=`, an album URL ends in the collection id.
    enum ItunesItem: Equatable {
        case song(String)
        case album(String)
    }

    static func itunesItem(in url: URL) -> ItunesItem? {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if let track = components?.queryItems?.first(where: { $0.name == "i" })?.value, isNumeric(track) {
            return .song(track)
        }
        guard url.pathComponents.contains("album") else { return nil }
        let collection = url.lastPathComponent
        return isNumeric(collection) ? .album(collection) : nil
    }

    /// The song.link page the platform links are read from. Anything without an iTunes id has no song.link shortcut.
    static func pageURL(forAppleMusic url: URL) -> URL? {
        switch itunesItem(in: url) {
        case .song(let id): URL(string: "https://song.link/i/\(id)")
        case .album(let id): URL(string: "https://album.link/i/\(id)")
        case nil: nil
        }
    }

    /// The link Flaccy shares: Flaccy's own page for the song or album (`services/flaccy-link`), which lists the same
    /// services, plays a preview and points people at Flaccy.
    static func flaccyLinkURL(forAppleMusic url: URL) -> URL? {
        switch itunesItem(in: url) {
        case .song(let id): FlaccyLink(kind: .song, id: id).pageURL
        case .album(let id): FlaccyLink(kind: .album, id: id).pageURL
        case nil: nil
        }
    }

    static func parse(html: String) -> Parsed {
        let empty = Parsed(title: nil, artist: nil, links: [])
        guard let open = html.range(of: "<script id=\"__NEXT_DATA__\" type=\"application/json\">"),
              let close = html.range(of: "</script>", range: open.upperBound..<html.endIndex),
              let json = try? JSONSerialization.jsonObject(with: Data(html[open.upperBound..<close.lowerBound].utf8)) as? [String: Any],
              let pageData = ((json["props"] as? [String: Any])?["pageProps"] as? [String: Any])?["pageData"] as? [String: Any]
        else { return empty }
        let entity = pageData["entityData"] as? [String: Any]
        var seen = Set<String>()
        var links = [Link]()
        for section in pageData["sections"] as? [[String: Any]] ?? [] {
            for raw in section["links"] as? [[String: Any]] ?? [] {
                guard let platform = raw["platform"] as? String,
                      let urlString = raw["url"] as? String,
                      let url = URL(string: urlString),
                      seen.insert(platform).inserted
                else { continue }
                links.append(Link(platform: platform, url: url))
            }
        }
        return Parsed(
            title: entity?["title"] as? String,
            artist: entity?["artistName"] as? String,
            links: links
        )
    }

    private static func isNumeric(_ value: String) -> Bool {
        !value.isEmpty && value.allSatisfy(\.isNumber)
    }
}

private nonisolated final class CachedResult: NSObject {
    let result: SonglinkResult
    init(result: SonglinkResult) { self.result = result }
}

private actor SonglinkThrottle {
    private var lastRequest: Date = .distantPast
    private let interval: TimeInterval = 6.0

    /// Reserves the next request slot before suspending so concurrent waiters
    /// serialize at `interval` spacing despite actor reentrancy.
    func wait() async {
        let target = max(Date(), lastRequest.addingTimeInterval(interval))
        lastRequest = target
        let delay = target.timeIntervalSinceNow
        if delay > 0 {
            try? await Task.sleep(for: .seconds(delay))
        }
    }
}
