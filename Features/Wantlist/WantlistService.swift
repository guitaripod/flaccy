import Foundation
import MidgarCore

/// Owns the persistent wantlist: merges freshly computed suggestions into the
/// store without resurrecting dismissed or acquired rows, resolves wanted rows
/// against the library after every sync, and caches the new-release watch.
final class WantlistService {

    static let shared = WantlistService()

    static let didResolveItems = Notification.Name("WantlistDidResolveItems")
    static let didChange = Notification.Name("WantlistDidChange")

    private let database = DatabaseManager.shared
    private var libraryObserver: NSObjectProtocol?
    private var unseenWantedCount = 0
    private var unseenRefreshGeneration = 0

    private static let releaseTTL: TimeInterval = 7 * 24 * 3600
    private static let releaseWindow: TimeInterval = 120 * 24 * 3600
    private static let releaseArtistLimit = 15

    private init() {
        libraryObserver = NotificationCenter.default.addObserver(
            forName: Library.didUpdateNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { WantlistService.shared.resolveAgainstLibrary() }
        }
        Task { @MainActor [weak self] in self?.refreshUnseenCount() }
    }

    nonisolated static func normKey(kind: WantlistKind, title: String, artist: String) -> String {
        kind.rawValue + "\u{0}" + (kind == .album
            ? WantlistOwnership.albumMatchKey(title: title, artist: artist)
            : WantlistOwnership.matchKey(title: title, artist: artist))
    }

    func wantedItems() -> [WantlistRecord] {
        (try? database.fetchWantlist(states: [WantlistState.wanted.rawValue])) ?? []
    }

    /// The albums the person said they own outside of the library.
    func heldAlbums() -> [WantlistRecord] {
        (try? database.fetchHeldAlbums()) ?? []
    }

    func merge(suggestions: [WantlistRecord]) {
        do {
            try database.mergeWantlistSuggestions(suggestions)
            refreshUnseenCount()
        } catch {
            MidgarLog.error("Wantlist merge failed: \(error.localizedDescription)", category: .database)
        }
    }

    /// Puts something on the list because the person asked, also when it had been taken off or was Flaccy's own suggestion.
    func addManual(kind: WantlistKind, title: String, artist: String, imageURL: String?) {
        do {
            try database.wantByHand(Self.byHand(kind: kind, title: title, artist: artist, imageURL: imageURL))
            refreshUnseenCount()
            NotificationCenter.default.post(name: Self.didChange, object: nil)
            MidgarLog.info("Wantlist manual add: \(title) — \(artist)", category: .content)
        } catch {
            MidgarLog.error("Wantlist manual add failed: \(error.localizedDescription)", category: .database)
        }
    }

    private static func byHand(kind: WantlistKind, title: String, artist: String, imageURL: String?) -> WantlistRecord {
        WantlistRecord(
            normKey: normKey(kind: kind, title: title, artist: artist),
            kind: kind.rawValue, title: title, artist: artist, imageURL: imageURL,
            state: WantlistState.wanted.rawValue, source: WantlistSource.manual.rawValue,
            score: 1000, reason: String(localized: "Added by you"), playCount: 0, addedAt: Date(),
            resolvedAt: nil, acknowledged: true
        )
    }

    /// Notes that the person owns an album outside of the library, so it is suggested no more. Answers what the list said of
    /// it before, for that to be put back.
    func own(title: String, artist: String, imageURL: String?) -> WantlistRecord? {
        var before: WantlistRecord?
        write("mark as owned") { before = try database.ownByHand(Self.byHand(kind: .album, title: title, artist: artist, imageURL: imageURL)) }
        return before
    }

    /// Takes that back: the album stands as it did `before`, or as one nothing was ever said of.
    func disown(title: String, artist: String, before: WantlistRecord?) {
        write("unmark as owned") { try database.disown(normKey: Self.normKey(kind: .album, title: title, artist: artist), before: before) }
    }

    /// Crosses something off the list because the person got it; an album is then theirs in Discover too.
    func markGot(normKey: String) {
        write("mark as got") { try database.gotWantlistItem(normKey: normKey) }
    }

    /// Writes to the list and tells everyone who shows it.
    private func write(_ deed: String, _ change: () throws -> Void) {
        do {
            try change()
            refreshUnseenCount()
            NotificationCenter.default.post(name: Self.didChange, object: nil)
        } catch {
            MidgarLog.error("Wantlist \(deed) failed: \(error.localizedDescription)", category: .database)
        }
    }

    func setState(_ state: WantlistState, normKey: String) {
        do {
            try database.updateWantlistState(
                normKey: normKey, state: state.rawValue,
                resolvedAt: state == .wanted ? nil : Date()
            )
            refreshUnseenCount()
            NotificationCenter.default.post(name: Self.didChange, object: nil)
        } catch {
            MidgarLog.error("Wantlist state update failed: \(error.localizedDescription)", category: .database)
        }
    }

    /// The cached badge count. Cell configuration reads this on the main thread,
    /// so it never waits on the database queue while a scan or lyrics query runs.
    func unseenCount() -> Int {
        unseenWantedCount
    }

    func markAllSeen() {
        do {
            try database.acknowledgeWantlist()
            unseenWantedCount = 0
            NotificationCenter.default.post(name: Self.didChange, object: nil)
        } catch {
            MidgarLog.error("Wantlist acknowledge failed: \(error.localizedDescription)", category: .database)
        }
    }

    private func refreshUnseenCount() {
        unseenRefreshGeneration += 1
        let generation = unseenRefreshGeneration
        let database = database
        Task.detached(priority: .utility) { [weak self] in
            let count = (try? database.unacknowledgedWantedCount()) ?? 0
            await MainActor.run {
                guard let self, self.unseenRefreshGeneration == generation else { return }
                guard self.unseenWantedCount != count else { return }
                self.unseenWantedCount = count
                NotificationCenter.default.post(name: Self.didChange, object: nil)
            }
        }
    }

    /// Crosses off wanted rows the library now covers and announces the wins.
    /// Gap and upgrade rows describe an already-owned album, so they resolve
    /// when the deficiency disappears (album completed / re-ripped lossless),
    /// and quietly retire if the album leaves the library altogether. A first
    /// scan's partial listing is never settled against: it would retire an
    /// album the scan has not read yet.
    func resolveAgainstLibrary() {
        guard !Library.shared.isListingPartial else { return }
        let albums = Library.shared.albums
        let ownership = WantlistOwnership(albums: albums, tracks: Library.shared.allTracks)
        let openDeficiencies = Set(Self.localSuggestions(albums: albums).map(\.normKey))
        let wanted = wantedItems()
        var resolved: [WantlistRecord] = []
        for item in wanted {
            let source = WantlistSource(rawValue: item.source)
            if source == .gap || source == .upgrade {
                guard !openDeficiencies.contains(item.normKey) else { continue }
                if ownership.ownsAlbum(name: item.title, artist: item.artist) {
                    do {
                        try database.updateWantlistState(
                            normKey: item.normKey, state: WantlistState.acquired.rawValue, resolvedAt: Date()
                        )
                        resolved.append(item)
                    } catch {
                        MidgarLog.error("Wantlist resolve write failed for \(item.normKey): \(error.localizedDescription)", category: .database)
                    }
                } else {
                    do {
                        try database.updateWantlistState(
                            normKey: item.normKey, state: WantlistState.dismissed.rawValue, resolvedAt: Date()
                        )
                    } catch {
                        MidgarLog.error("Wantlist retire write failed for \(item.normKey): \(error.localizedDescription)", category: .database)
                    }
                }
                continue
            }
            let owned: Bool
            switch WantlistKind(rawValue: item.kind) {
            case .album: owned = ownership.ownsAlbum(name: item.title, artist: item.artist)
            case .track: owned = ownership.ownsTrack(title: item.title, artist: item.artist)
            case .artist: owned = ownership.hasArtist(item.artist)
            case nil: owned = false
            }
            guard owned else { continue }
            do {
                try database.updateWantlistState(
                    normKey: item.normKey, state: WantlistState.acquired.rawValue, resolvedAt: Date()
                )
                resolved.append(item)
            } catch {
                MidgarLog.error("Wantlist resolve write failed for \(item.normKey): \(error.localizedDescription)", category: .database)
            }
        }
        guard !resolved.isEmpty else { return }
        let names = resolved.map { $0.kind == WantlistKind.artist.rawValue ? $0.artist : $0.title }
        MidgarLog.info("Wantlist resolved \(resolved.count) items: \(names.joined(separator: ", "))", category: .content)
        refreshUnseenCount()
        NotificationCenter.default.post(name: Self.didResolveItems, object: nil, userInfo: ["names": names])
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    /// Gap: album where the highest track number exceeds the owned count.
    /// Upgrade: album where every track with a known codec is lossy.
    ///
    /// Keyed by the lead of the artist, not the name shown, so what was taken off the list stays off it however the
    /// library comes to show the artist.
    nonisolated static func localSuggestions(albums: [Album]) -> [WantlistRecord] {
        var records: [WantlistRecord] = []
        let now = Date()
        for album in albums {
            let key = normKey(kind: .album, title: album.title, artist: LibraryHygiene.primaryArtist(album.artist))
            let owned = album.tracks.count
            let total = album.tracks.map(\.trackNumber).max() ?? 0
            if owned >= 2, total > owned, total <= 50 {
                records.append(WantlistRecord(
                    normKey: key + "\u{0}gap",
                    kind: WantlistKind.album.rawValue, title: album.title, artist: album.artist,
                    imageURL: nil, state: WantlistState.wanted.rawValue, source: WantlistSource.gap.rawValue,
                    score: 800 + Double(owned) / Double(total) * 100,
                    reason: String(localized: "You own \(owned) of \(total) tracks"),
                    playCount: 0, addedAt: now, resolvedAt: nil, acknowledged: false
                ))
            }

            let codecs = album.tracks.compactMap(\.codec)
            if codecs.count == album.tracks.count, !album.tracks.isEmpty, album.tracks.allSatisfy({ !$0.isLossless }) {
                let codec = codecs.first?.uppercased() ?? "lossy"
                records.append(WantlistRecord(
                    normKey: key + "\u{0}upgrade",
                    kind: WantlistKind.album.rawValue, title: album.title, artist: album.artist,
                    imageURL: nil, state: WantlistState.wanted.rawValue, source: WantlistSource.upgrade.rawValue,
                    score: 300,
                    reason: String(localized: "In library as \(codec) — get it lossless"),
                    playCount: 0, addedAt: now, resolvedAt: nil, acknowledged: false
                ))
            }
        }
        return records
    }

    // MARK: New-release watch

    func cachedNewReleases() -> [NewReleaseRecord] {
        ((try? database.fetchNewReleases()) ?? []).filter {
            $0.releaseDate > Date().addingTimeInterval(-Self.releaseWindow)
        }
    }

    /// Refreshes the release cache from the iTunes Search API at most once per
    /// week, watching the listener's top local artists plus wantlisted artists.
    func refreshNewReleasesIfStale(topArtists: [String]) async -> Bool {
        if let fetchedAt = (try? database.newReleasesFetchedAt()) ?? nil,
           Date().timeIntervalSince(fetchedAt) < Self.releaseTTL {
            return false
        }
        let ownership = await MainActor.run {
            WantlistOwnership(albums: Library.shared.albums, tracks: Library.shared.allTracks)
        }
        let wantedArtists = wantedItems().map(\.artist)
        var seen = Set<String>()
        let watchlist = (topArtists + wantedArtists)
            .filter { CatalogMatch.isSomebody($0) && seen.insert($0.lowercased()).inserted }
            .prefix(Self.releaseArtistLimit)

        var releases: [NewReleaseRecord] = []
        var failedArtists: [String] = []
        let cutoff = Date().addingTimeInterval(-Self.releaseWindow)
        for (index, artist) in watchlist.enumerated() {
            if index > 0 {
                try? await Task.sleep(for: .seconds(1))
            }
            guard let found = await Self.fetchITunesAlbums(artist: artist) else {
                failedArtists.append(artist)
                continue
            }
            for album in found {
                guard album.releaseDate > cutoff,
                      !ownership.ownsAlbum(name: album.albumTitle, artist: album.artist) else { continue }
                releases.append(album)
            }
        }
        if !failedArtists.isEmpty {
            MidgarLog.error("New-release watch: fetch failed for \(failedArtists.joined(separator: ", "))", category: .content)
            let failed = Set(failedArtists.map { $0.lowercased() })
            let retained = ((try? database.fetchNewReleases()) ?? []).filter { failed.contains($0.artist.lowercased()) }
            releases.append(contentsOf: retained)
        }
        do {
            try database.replaceNewReleases(releases)
            MidgarLog.info("New-release watch: \(releases.count) releases across \(watchlist.count) artists", category: .content)
        } catch {
            MidgarLog.error("New-release cache write failed: \(error.localizedDescription)", category: .database)
        }
        return true
    }

    /// The artist's own albums however iTunes spells their name. A record carries the name the library has for them, which
    /// is what it owns their albums under.
    private nonisolated static func fetchITunesAlbums(artist: String) async -> [NewReleaseRecord]? {
        guard let results = await searchITunes([
            URLQueryItem(name: "term", value: artist),
            URLQueryItem(name: "entity", value: "album"),
            URLQueryItem(name: "attribute", value: "artistTerm"),
        ]) else { return nil }

        let formatter = ISO8601DateFormatter()
        let now = Date()
        return results.compactMap { entry in
            guard let name = entry["collectionName"] as? String,
                  let resultArtist = entry["artistName"] as? String,
                  CatalogMatch.isSameArtist(resultArtist, artist),
                  let dateString = entry["releaseDate"] as? String,
                  let releaseDate = formatter.date(from: dateString) else { return nil }
            return NewReleaseRecord(
                artist: artist,
                albumTitle: name,
                releaseDate: releaseDate,
                imageURL: (entry["artworkUrl100"] as? String)?.replacingOccurrences(of: "100x100", with: "600x600"),
                storeURL: entry["collectionViewUrl"] as? String,
                fetchedAt: now
            )
        }
    }

    // MARK: Previews

    /// A preview of the song itself, nil rather than one of a song it is easily taken for.
    nonisolated static func fetchPreviewURL(title: String, artist: String) async -> URL? {
        guard let wanted = CatalogMatch.Wanted(title: title, artist: artist),
              let words = wanted.searches.first,
              let results = await searchITunes([
                  URLQueryItem(name: "term", value: words),
                  URLQueryItem(name: "entity", value: "song"),
              ])
        else { return nil }
        let match = try? await MetadataSources.shared.matching(wanted, among: results) { entry in
            guard let name = entry["trackName"] as? String, let credit = entry["artistName"] as? String else { return nil }
            return (name, credit)
        }
        return (match?["previewUrl"] as? String).flatMap { URL(string: $0) }
    }

    /// The first 25 answers of an iTunes search, nil when it did not answer.
    private nonisolated static func searchITunes(_ items: [URLQueryItem]) async -> [[String: Any]]? {
        guard let url = URL("https://itunes.apple.com/search", query: items + [URLQueryItem(name: "limit", value: "25")]),
              let (data, response) = try? await ITunesSearchClient().data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return json["results"] as? [[String: Any]]
    }
}
