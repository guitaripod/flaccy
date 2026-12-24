import MidgarCore
#if DEBUG && os(iOS) && targetEnvironment(simulator)
import FlaccyCore
import UIKit

/// Everything the screenshot demo adds on top of `ScreenshotSeeder`'s fictional
/// library, so that every screen the app has is full, different from its
/// neighbours and identical on every launch: playlists, a persisted queue,
/// lyrics, a wantlist with its own art, settled and given-up metadata work.
/// Reachable only on the Simulator in DEBUG builds, and only with
/// `--seed-screenshots`; `DemoRouter` turns `FLACCY_ROUTE` into one screen.
enum DemoMode {

    static let version = 11
    private static let versionKey = "flaccy.demo.version"

    static var environment: [String: String] { ProcessInfo.processInfo.environment }

    private static let historyModeKey = "flaccy.demo.historyMode"

    static var isDayOne: Bool { environment["FLACCY_ROUTE"] == "home-dayone" }
    static var isEmptyLibrary: Bool { ["home-empty", "library-empty"].contains(environment["FLACCY_ROUTE"]) }
    static var isHomeRoute: Bool { environment["FLACCY_ROUTE"]?.hasPrefix("home") == true }

    /// The empty-history Home needs a library nobody has played, the first-run
    /// Home needs no library at all, and every other route needs the played
    /// one, so switching between them reseeds.
    private static func switchedHistoryMode() -> Bool {
        let mode = isEmptyLibrary ? "empty" : (isDayOne ? "dayOne" : "played")
        let previous = UserDefaults.standard.string(forKey: historyModeKey)
        UserDefaults.standard.set(mode, forKey: historyModeKey)
        return previous != mode
    }

    static func eraseIfStale(_ db: DatabaseManager) {
        let switched = switchedHistoryMode()
        guard UserDefaults.standard.integer(forKey: versionKey) != version || switched else { return }
        do {
            try db.eraseDemoContent()
            eraseDemoFiles()
            MidgarLog.info("Demo: stale content erased for version \(version)", category: .database)
        } catch {
            MidgarLog.error("Demo: erase failed: \(error.localizedDescription)", category: .database)
        }
    }

    private static let genreTags: [String: [String]] = [
        "Progressive": ["progressive", "art rock", "cinematic", "night drive", "atmospheric"],
        "Ambient": ["ambient", "drone", "field recording", "slow", "winter"],
        "Indie": ["indie", "lo-fi", "bedroom pop", "jangle", "city pop"],
        "Post-Rock": ["post-rock", "instrumental", "crescendo", "wide open", "melancholic"],
        "Soul": ["soul", "neo soul", "warm", "late night", "vocal"],
        "Electronic": ["electronic", "downtempo", "synth", "glitch", "night"],
        "Folk": ["folk", "acoustic", "storytelling", "autumn", "hushed"],
        "Dream Pop": ["dream pop", "shoegaze", "hazy", "ethereal", "reverb"],
        "Jazz": ["jazz", "modal", "trio", "after hours", "improvised"],
        "Nordic": ["nordic", "folk electronica", "cold", "spacious", "northern lights"],
        "Classical": ["classical", "chamber", "contemporary", "études", "strings"],
    ]

    /// Fills the in-memory and disk caches that would otherwise be answered by
    /// the network: artist portraits (the seeded cover art of their first
    /// album), genre tags, popular songs and similar artists. Run on every
    /// launch because the detail cache lives in memory.
    static func primeCaches() {
        for artist in Set(ScreenshotSeeder.catalog.map(\.artist)) {
            guard let album = ScreenshotSeeder.catalog.first(where: { $0.artist == artist }) else { continue }
            storePortrait(artist: artist, from: album)
        }
        for spec in wantedSpecs where spec.kind == .artist {
            storePortrait(artist: spec.artist, from: portraitSource(for: spec.artist))
        }
        Task {
            for _ in 0..<80 {
                if Library.shared.albums.count >= ScreenshotSeeder.catalog.count { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
            await seedDetailCache()
        }
    }

    private static func portraitSource(for artist: String) -> ScreenshotSeeder.DemoAlbum {
        let hash = artist.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }
        let base = UIColor(hue: CGFloat(hash) / 360, saturation: 0.55, brightness: 0.34, alpha: 1)
        let dark = UIColor(hue: CGFloat(hash) / 360, saturation: 0.6, brightness: 0.1, alpha: 1)
        let accent = UIColor(hue: CGFloat(hash) / 360, saturation: 0.35, brightness: 0.95, alpha: 1)
        return ScreenshotSeeder.DemoAlbum(
            artist: artist, title: artist, year: "", genre: "", bitDepth: 16, sampleRate: 44100,
            top: base.cgColor, bottom: dark.cgColor, accent: accent.cgColor, motif: hash % 10, tracks: []
        )
    }

    private static func storePortrait(artist: String, from album: ScreenshotSeeder.DemoAlbum) {
        guard let data = CoverArtRenderer.render(album) else { return }
        ImageCache.shared.store(data: data, forKey: ArtistImageService.cacheKey(for: artist))
    }

    private static func seedDetailCache() async {
        var tags: [String: [String]] = [:]
        var popular: [String: [(name: String, playCount: Int, rank: Int)]] = [:]
        let artists = Array(Set(ScreenshotSeeder.catalog.map(\.artist))).sorted()
        for artist in artists {
            let owned = ScreenshotSeeder.catalog.filter { $0.artist == artist }
            tags[artist.lowercased()] = genreTags[owned.first?.genre ?? ""] ?? ["electronic"]
            let ranked = owned.flatMap { album in album.tracks.map { (album, $0) } }
                .sorted { ScreenshotSeeder.playCount(album: $0.0, track: $0.1) > ScreenshotSeeder.playCount(album: $1.0, track: $1.1) }
            popular[artist.lowercased()] = ranked.prefix(5).enumerated().map {
                (name: $0.element.1.title, playCount: ScreenshotSeeder.playCount(album: $0.element.0, track: $0.element.1) * 37, rank: $0.offset + 1)
            }
        }
        await DetailEnrichmentCache.shared.seedDemo(tags: tags, popular: popular)
    }

    /// Removes the audio files an earlier demo version wrote, so a renamed or
    /// dropped album cannot come back from disk as a stray artist.
    private static func eraseDemoFiles() {
        let fileManager = FileManager.default
        let root = LibraryPaths.root
        for item in (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            try? fileManager.removeItem(at: item)
        }
    }

    static func seedSupplements(db: DatabaseManager) {
        seedPlaylists(db: db)
        seedLyrics(db: db)
        seedWantlist(db: db)
        seedEnrichment(db: db)
        seedHomeHistory(db: db)
        UserDefaults.standard.set(version, forKey: versionKey)
        MidgarLog.info("Demo: supplements seeded (version \(version))", category: .content)
    }

    private static func path(_ albumTitle: String, _ number: Int) -> String? {
        guard let album = ScreenshotSeeder.catalog.first(where: { $0.title == albumTitle }),
              let track = album.tracks.first(where: { $0.number == number })
        else { return nil }
        return ScreenshotSeeder.relativePath(album: album, track: track)
    }

    private static let homeQueueAlbum = "Parallax Hours"
    private static let homeQueueIndex = 4
    private static let homeQueueElapsed = 130.0

    /// Yesterday at 10:30 pm, so the Continue card reads "last night".
    private static func lastNight(now: Date = Date()) -> Date {
        let calendar = Calendar.current
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        return calendar.date(bySettingHour: 22, minute: 30, second: 0, of: yesterday) ?? yesterday
    }

    /// An album queue paused at track 5 of 9 with about 18 minutes left,
    /// saved last night, which is what Home restores into its Continue card.
    private static func applyHomeQueue() {
        let defaults = UserDefaults.standard
        guard let album = ScreenshotSeeder.catalog.first(where: { $0.title == homeQueueAlbum }) else { return }
        let paths = album.tracks.map { ScreenshotSeeder.relativePath(album: album, track: $0) }
        defaults.set(paths, forKey: "flaccy.queue.paths")
        defaults.set(homeQueueIndex, forKey: "flaccy.queue.index")
        defaults.set(paths[homeQueueIndex], forKey: "flaccy.queue.currentPath")
        defaults.set(homeQueueElapsed, forKey: "flaccy.queue.elapsed")
        defaults.set(false, forKey: "flaccy.queue.shuffle")
        defaults.set(0, forKey: "flaccy.queue.repeat")
        defaults.removeObject(forKey: "flaccy.queue.originalPaths")
        let context = PlaybackContext(
            kind: .album,
            id: HomeKeys.album(title: album.title, credit: album.artist),
            title: album.title,
            subtitle: album.artist
        )
        if let data = try? JSONEncoder().encode(context) { defaults.set(data, forKey: "flaccy.queue.context") }
        defaults.set(lastNight().timeIntervalSince1970, forKey: "flaccy.queue.savedAt")
    }

    private static func clearHomeQueue() {
        for key in ["paths", "index", "currentPath", "elapsed", "shuffle", "repeat", "originalPaths", "context", "savedAt"] {
            UserDefaults.standard.removeObject(forKey: "flaccy.queue.\(key)")
        }
    }

    /// Albums, a playlist, a mix and a radio the person "started" recently,
    /// written where `RecentContextStore` reads them.
    private static func seedRecentContexts(db: DatabaseManager) {
        let now = Date()
        func album(_ title: String) -> PlaybackContext? {
            guard let found = ScreenshotSeeder.catalog.first(where: { $0.title == title }) else { return nil }
            return PlaybackContext(
                kind: .album, id: HomeKeys.album(title: found.title, credit: found.artist),
                title: found.title, subtitle: found.artist
            )
        }
        var contexts: [PlaybackContext] = []
        if let context = album("Cassini") { contexts.append(context) }
        if let playlist = ((try? db.fetchAllPlaylists()) ?? []).first(where: { $0.name == "Night Drive" }), let id = playlist.id {
            contexts.append(PlaybackContext(kind: .playlist, id: String(id), title: playlist.name, subtitle: ""))
        }
        contexts.append(PlaybackContext(kind: .mix, id: "heavy-rotation", title: "Heavy Rotation", subtitle: ""))
        for title in ["Aurorae", "Midnatt", "Tidal Glass", "Velvet Arithmetic"] {
            if let context = album(title) { contexts.append(context) }
        }
        contexts.append(AudioPlayer.libraryRadioContext)
        let entries = contexts.enumerated().map { offset, context in
            RecentContexts.Entry(context: context, playedAt: now.addingTimeInterval(-Double(offset + 1) * 5400))
        }
        if let data = try? JSONEncoder().encode(RecentContexts(entries: entries)) {
            UserDefaults.standard.set(data, forKey: "flaccy.home.recentContexts")
        }
    }

    private static let currentWeekPlays = [3, 5, 2, 6, 4, 7, 5]
    private static let previousWeekPlays = [2, 3, 4, 1, 3, 2, 3]

    /// Plays on today's month and day a year ago (the On This Day card) and a
    /// busy-then-busier fortnight (the This Week card).
    private static func seedHomeHistory(db: DatabaseManager) {
        guard !isDayOne else {
            UserDefaults.standard.removeObject(forKey: "flaccy.home.recentContexts")
            return
        }
        seedRecentContexts(db: db)
        let calendar = Calendar.current
        let now = Date()
        var records: [ScrobbleRecord] = []

        func scrobble(_ album: ScreenshotSeeder.DemoAlbum, _ track: ScreenshotSeeder.DemoTrack, at date: Date) {
            records.append(ScrobbleRecord(
                trackTitle: track.title, artist: album.artist, albumTitle: album.title,
                timestamp: date, duration: Int(track.duration), submitted: true
            ))
        }

        if let memory = ScreenshotSeeder.catalog.first(where: { $0.title == "Aurorae" }),
           let yearAgo = calendar.date(byAdding: .year, value: -1, to: now) {
            for (offset, track) in (memory.tracks + memory.tracks.prefix(2)).enumerated() {
                let evening = calendar.date(bySettingHour: 19, minute: 5 + offset * 6, second: 0, of: yearAgo) ?? yearAgo
                scrobble(memory, track, at: evening)
            }
        }

        let albums = ScreenshotSeeder.catalog
        var cursor = 0
        func spread(_ counts: [Int], startingDaysAgo: Int) {
            for (index, count) in counts.enumerated() {
                let daysAgo = startingDaysAgo - index
                guard let day = calendar.date(byAdding: .day, value: -daysAgo, to: now) else { continue }
                for play in 0..<count {
                    let album = albums[cursor % albums.count]
                    let track = album.tracks[(cursor / albums.count + play) % album.tracks.count]
                    cursor += 1
                    let hour = 8 + (play * 3 + index) % 12
                    let stamp = calendar.date(bySettingHour: hour, minute: (play * 11) % 60, second: 0, of: day) ?? day
                    if stamp < now { scrobble(album, track, at: stamp) }
                }
            }
        }
        spread(previousWeekPlays, startingDaysAgo: 13)
        spread(currentWeekPlays, startingDaysAgo: 6)
        try? db.insertScrobbles(records)
    }

    private static let queueSpec: [(String, Int)] = [
        ("Parallax Hours", 1), ("Aurorae", 1), ("Parallax Hours", 2), ("Parallax Hours", 3),
        ("Cassini", 2), ("Midnatt", 1), ("Tidal Glass", 1), ("Field Lines", 1), ("Ravine", 2),
        ("Southern Cross", 1), ("Ember & Ash", 1), ("Almagest", 1), ("Nightglow", 2), ("Statuary", 2),
    ]

    /// Persists the queue the player restores on launch, every launch, so Now
    /// Playing, Queue and Lyrics always open on the same paused moment unless
    /// `FLACCY_QUEUE_INDEX` / `FLACCY_ELAPSED` move it.
    static func applyPlaybackState() {
        if isDayOne || isEmptyLibrary {
            clearHomeQueue()
            return
        }
        if isHomeRoute {
            applyHomeQueue()
            return
        }
        for key in ["context", "savedAt"] {
            UserDefaults.standard.removeObject(forKey: "flaccy.queue.\(key)")
        }
        if environment["FLACCY_NO_QUEUE"] == "1" {
            for key in ["paths", "index", "currentPath", "elapsed", "shuffle", "repeat", "originalPaths"] {
                UserDefaults.standard.removeObject(forKey: "flaccy.queue.\(key)")
            }
            return
        }
        let paths = queueSpec.compactMap { path($0.0, $0.1) }
        let index = Int(environment["FLACCY_QUEUE_INDEX"] ?? "") ?? 2
        let elapsed = Double(environment["FLACCY_ELAPSED"] ?? "") ?? 47
        let defaults = UserDefaults.standard
        defaults.set(paths, forKey: "flaccy.queue.paths")
        defaults.set(index, forKey: "flaccy.queue.index")
        defaults.set(paths.indices.contains(index) ? paths[index] : paths.first, forKey: "flaccy.queue.currentPath")
        defaults.set(elapsed, forKey: "flaccy.queue.elapsed")
        defaults.set(false, forKey: "flaccy.queue.shuffle")
        defaults.set(0, forKey: "flaccy.queue.repeat")
        defaults.removeObject(forKey: "flaccy.queue.originalPaths")
    }

    private static let playlistSpec: [(String, [(String, Int)])] = [
        ("Night Drive", [("Parallax Hours", 2), ("Cassini", 2), ("Signal Bloom", 2), ("Nightglow", 2), ("Midnatt", 1),
                         ("Almagest", 1), ("Vantablack Sun", 1), ("Radio Silence", 1), ("Field Lines", 1)]),
        ("Rain on the Roof", [("Aurorae", 1), ("Tidal Glass", 1), ("Overwinter", 1), ("Longshore Drift", 1),
                              ("Aurorae", 3), ("Tidal Glass", 3), ("Overwinter", 3)]),
        ("Deep Focus", [("Almagest", 2), ("Signal Bloom", 1), ("Statuary", 1), ("Ravine", 1), ("Vantablack Sun", 2),
                        ("Field Lines", 4), ("Almagest", 4), ("Ledger of Small Hours", 1)]),
        ("Sunday Slow", [("Ember & Ash", 1), ("Velvet Arithmetic", 1), ("Saltwater Gospel", 1), ("Lantern Year", 2),
                         ("Southern Cross", 1), ("Tradewinds", 1), ("Ember & Ash", 5), ("Velvet Arithmetic", 5),
                         ("Greenhouse Hymns", 1), ("Saltwater Gospel", 3), ("Tradewinds", 3)]),
    ]

    private static func seedPlaylists(db: DatabaseManager) {
        for (name, tracks) in playlistSpec {
            guard let playlist = try? db.createPlaylist(name: name), let id = playlist.id else { continue }
            for (album, number) in tracks {
                guard let relative = path(album, number) else { continue }
                try? db.addTrackToPlaylist(playlistId: id, trackFileURL: relative)
            }
        }
    }

    private static func seedLyrics(db: DatabaseManager) {
        let lyrics: [(String, String, String)] = [
            ("Glass Horizon", "Kestrel Vale", """
            [00:09.00]The morning is a pane of glass
            [00:14.20]We stand behind it, breathing slow
            [00:19.80]Everything the light forgot
            [00:25.10]Comes back as colour, soft and low
            [00:32.00]Hold the horizon like a sleeping bird
            [00:37.40]Do not startle it with words
            [00:43.00]Cold blue edge of a coming day
            [00:48.60]Let it open, let it stay
            """),
            ("Saturn Blue", "Virelle", """
            [00:12.00]Rings of ice and radio static
            [00:17.50]Sing me back to where we met
            [00:23.00]Every orbit is a letter
            [00:28.40]That the dark has not sent yet
            [00:35.00]Saturn blue, Saturn blue
            [00:40.50]I was never far from you
            [00:46.00]Spinning slow and spinning wide
            [00:51.50]With the whole sky on our side
            """),
        ]
        for (title, artist, synced) in lyrics {
            try? db.saveLyrics(LyricsRecord(
                trackTitle: title, artist: artist, syncedLyrics: synced, plainLyrics: nil,
                instrumental: false, fetchedAt: Date(), revision: LyricsResolution.revision
            ))
        }
    }

    private struct WantedSpec {
        let kind: WantlistKind
        let source: WantlistSource
        let title: String
        let artist: String
        var owned = 0
        var likeness = ""
        let plays: Int
        let motif: Int
        let top: UInt32
        let bottom: UInt32
        let accent: UInt32

        /// Why it is on the list, in the words `WantlistViewModel` has for it.
        var reason: String {
            switch source {
            case .loved: String(localized: "Loved on Last.fm")
            case .discovery: String(localized: "Because you play \(likeness)")
            default:
                String(localized: "\(plays) plays on Last.fm") + (owned > 0 ? String(localized: " · you own \(owned) of its tracks") : "")
            }
        }
    }

    private static let wantedSpecs: [WantedSpec] = [
        WantedSpec(kind: .album, source: .history, title: "Lowlight Atlas", artist: "Meridian Wolde",
                   plays: 64, motif: 4, top: 0x2B1A46, bottom: 0x0C0714, accent: 0xFF6B9D),
        WantedSpec(kind: .album, source: .history, title: "Harbour Arithmetic", artist: "Kestrel Vale",
                   owned: 2, plays: 41, motif: 8, top: 0x0E3B4A, bottom: 0x061318, accent: 0x6FE3C8),
        WantedSpec(kind: .album, source: .history, title: "Brass Weather", artist: "Monsoon Atlas",
                   plays: 37, motif: 1, top: 0x123A2E, bottom: 0x05120D, accent: 0x8FE6C0),
        WantedSpec(kind: .album, source: .history, title: "Ninth Lantern", artist: "Ashgrove",
                   plays: 29, motif: 7, top: 0x3A2E14, bottom: 0x110D06, accent: 0xE6C36F),
        WantedSpec(kind: .album, source: .history, title: "Paper Moons", artist: "Novaeu",
                   plays: 22, motif: 6, top: 0x4A2C12, bottom: 0x140A05, accent: 0xFFB24A),
        WantedSpec(kind: .album, source: .history, title: "Glasswork", artist: "Halden Reef",
                   plays: 18, motif: 2, top: 0x0C333A, bottom: 0x041114, accent: 0x63E0D0),
        WantedSpec(kind: .track, source: .history, title: "Lowlight", artist: "Meridian Wolde",
                   plays: 33, motif: 0, top: 0, bottom: 0, accent: 0),
        WantedSpec(kind: .track, source: .history, title: "Brass Weather", artist: "Monsoon Atlas",
                   plays: 27, motif: 0, top: 0, bottom: 0, accent: 0),
        WantedSpec(kind: .track, source: .loved, title: "Winter Orchard", artist: "Ashgrove",
                   plays: 0, motif: 0, top: 0, bottom: 0, accent: 0),
        WantedSpec(kind: .track, source: .history, title: "Static Orchard", artist: "Cobalt Fields",
                   plays: 19, motif: 0, top: 0, bottom: 0, accent: 0),
        WantedSpec(kind: .track, source: .loved, title: "Low Country Waltz", artist: "Odessa Grey",
                   plays: 0, motif: 0, top: 0, bottom: 0, accent: 0),
        WantedSpec(kind: .artist, source: .discovery, title: "Pale Meridian", artist: "Pale Meridian",
                   likeness: "Meridian Wolde", plays: 0, motif: 0, top: 0, bottom: 0, accent: 0),
        WantedSpec(kind: .artist, source: .discovery, title: "Northern Ledger", artist: "Northern Ledger",
                   likeness: "Kestrel Vale", plays: 0, motif: 0, top: 0, bottom: 0, accent: 0),
        WantedSpec(kind: .artist, source: .discovery, title: "Sable Harbour", artist: "Sable Harbour",
                   likeness: "Solveig", plays: 0, motif: 0, top: 0, bottom: 0, accent: 0),
        WantedSpec(kind: .artist, source: .discovery, title: "Iris Quarry", artist: "Iris Quarry",
                   likeness: "Virelle", plays: 0, motif: 0, top: 0, bottom: 0, accent: 0),
        WantedSpec(kind: .album, source: .discovery, title: "Salt Atlas", artist: "Pale Meridian",
                   likeness: "Meridian Wolde", plays: 0, motif: 3, top: 0x1F2C2E, bottom: 0x080D0E, accent: 0x9AE6B4),
        WantedSpec(kind: .album, source: .discovery, title: "Evening Cartography", artist: "Northern Ledger",
                   likeness: "Kestrel Vale", plays: 0, motif: 9, top: 0x1A2740, bottom: 0x070A12, accent: 0x7FB8FF),
        WantedSpec(kind: .album, source: .discovery, title: "Harbour Lights", artist: "Sable Harbour",
                   likeness: "Solveig", plays: 0, motif: 5, top: 0x431A28, bottom: 0x13070B, accent: 0xFF93A8),
    ]

    private static func coverURL(_ title: String, _ artist: String) -> String {
        "demo://cover/\(title)/\(artist)".replacingOccurrences(of: " ", with: "-")
    }

    private static func storeCover(_ spec: WantedSpec, url: String) {
        let album = ScreenshotSeeder.DemoAlbum(
            artist: spec.artist, title: spec.title, year: "", genre: "", bitDepth: 16, sampleRate: 44100,
            top: ScreenshotSeeder.rgb(spec.top), bottom: ScreenshotSeeder.rgb(spec.bottom),
            accent: ScreenshotSeeder.rgb(spec.accent), motif: spec.motif, tracks: []
        )
        guard let data = CoverArtRenderer.render(album) else { return }
        ImageCache.shared.store(data: data, forKey: url)
    }

    private static func seedWantlist(db: DatabaseManager) {
        let now = Date()
        var records: [WantlistRecord] = []
        for (offset, spec) in wantedSpecs.enumerated() {
            let hasCover = spec.kind == .album
            let url = hasCover ? coverURL(spec.title, spec.artist) : nil
            if let url { storeCover(spec, url: url) }
            records.append(WantlistRecord(
                normKey: "\(spec.kind.rawValue)|\(spec.source.rawValue)|\(spec.title)|\(spec.artist)",
                kind: spec.kind.rawValue, title: spec.title, artist: spec.artist, imageURL: url,
                state: WantlistState.wanted.rawValue, source: spec.source.rawValue,
                score: Double(1000 - offset * 10), reason: spec.reason, playCount: spec.plays,
                addedAt: now, resolvedAt: nil, acknowledged: true
            ))
        }
        do {
            try db.mergeWantlistSuggestions(records)
        } catch {
            MidgarLog.error("Demo: wantlist seed failed: \(error.localizedDescription)", category: .database)
        }

        let releases: [(String, String, Int, Int, UInt32, UInt32, UInt32)] = [
            ("Hibernal Signals", "Kestrel Vale", 4, 4, 0x0E3B4A, 0x061318, 0x6FE3C8),
            ("Perihelion", "Virelle", 11, 6, 0x2E1550, 0x0B0518, 0xC79BFF),
            ("Havsbris", "Solveig", 19, 9, 0x1A2740, 0x070A12, 0x7FB8FF),
            ("Candle Season", "Marisol Vane", 33, 5, 0x45162A, 0x14060C, 0xFF8FA3),
            ("Tide Table", "Halden Reef", 52, 8, 0x0C333A, 0x041114, 0x63E0D0),
        ]
        var newReleases: [NewReleaseRecord] = []
        for (title, artist, daysAgo, motif, top, bottom, accent) in releases {
            let url = coverURL(title, artist)
            let spec = WantedSpec(
                kind: .album, source: .history, title: title, artist: artist, plays: 0,
                motif: motif, top: top, bottom: bottom, accent: accent
            )
            storeCover(spec, url: url)
            newReleases.append(NewReleaseRecord(
                id: nil, artist: artist, albumTitle: title,
                releaseDate: now.addingTimeInterval(-Double(daysAgo) * 86_400),
                imageURL: url, storeURL: nil, fetchedAt: now
            ))
        }
        try? db.replaceNewReleases(newReleases)
    }

    private static func seedEnrichment(db: DatabaseManager) {
        let settled: EnrichmentFields = [.cover, .year, .genre, .genreAsked]
        let givenUp: Set<String> = ["Ravine|The Hollowmen", "Lantern Year|Ashgrove", "Statuary|Novaeu"]
        let now = Date()
        for album in ScreenshotSeeder.catalog {
            let key = EnrichmentKey.album(title: album.title, artist: album.artist)
            let exhausted = givenUp.contains("\(album.title)|\(album.artist)")
            try? db.upsertEnrichmentRecord(EnrichmentRecord(
                scope: .album, key: key, version: EnrichmentScope.album.currentVersion,
                status: exhausted ? .exhausted : .satisfied, fields: exhausted ? [.cover] : settled,
                attempts: exhausted ? 4 : 1, lastAttemptAt: now, nextEligibleAt: nil,
                lastFailure: exhausted ? .notFound : nil
            ))
        }
        for artist in Set(ScreenshotSeeder.catalog.map(\.artist)) {
            let exhausted = artist == "Corvid and Crane"
            try? db.upsertEnrichmentRecord(EnrichmentRecord(
                scope: .artist, key: EnrichmentKey.artist(artist), version: EnrichmentScope.artist.currentVersion,
                status: exhausted ? .exhausted : .satisfied, fields: exhausted ? [] : [.artistBio],
                attempts: exhausted ? 4 : 1, lastAttemptAt: now, nextEligibleAt: nil,
                lastFailure: exhausted ? .notFound : nil
            ))
        }
    }

    /// The share sheet as a person reaches it from Now Playing: the song's own
    /// row carries no decoded cover, so the sheet has to find the release in the
    /// library itself.
    @MainActor
    static var libraryShare: FlaccyShareContent {
        let result = fakeSonglink
        let album = Library.shared.albums.first {
            $0.title == ScreenshotSeeder.heroAlbum && $0.artist == ScreenshotSeeder.heroArtist
        }
        let track = album?.tracks.first { $0.title == ScreenshotSeeder.heroTrack } ?? album?.tracks.first
        return FlaccyShareContent(
            link: FlaccyLink(url: result.pageURL)!,
            title: track?.title ?? ScreenshotSeeder.heroTrack,
            artist: album?.artist ?? ScreenshotSeeder.heroArtist,
            subtitle: album?.title,
            artwork: nil,
            artworkURL: nil,
            platformLinks: result.platformLinks,
            libraryTrack: track,
            libraryAlbum: album
        )
    }

    static var fakeShare: FlaccyShareContent {
        let result = fakeSonglink
        return FlaccyShareContent(
            link: FlaccyLink(url: result.pageURL)!,
            title: "Get Lucky",
            artist: "Daft Punk, Pharrell Williams & Nile Rodgers",
            subtitle: "Random Access Memories · 2013",
            artwork: nil,
            artworkURL: URL(string: "https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/e8/43/5f/e8435ffa-b6b9-b171-40ab-4ff3959ab661/886443919266.jpg/600x600bb.jpg"),
            platformLinks: result.platformLinks,
            libraryTrack: nil,
            libraryAlbum: nil
        )
    }

    static var fakeSonglink: SonglinkResult {
        func link(_ key: String, _ name: String, _ icon: String, _ tint: UInt) -> PlatformLink {
            PlatformLink(
                key: key, displayName: name, url: URL(string: "https://example.com/\(key)")!,
                iconName: icon, tintColorHex: tint
            )
        }
        return SonglinkResult(
            pageURL: URL(string: "https://flaccy.link/s/617154366")!,
            platformLinks: [
                link("appleMusic", "Apple Music", "music.note", 0xFC3C44),
                link("youtubeMusic", "YouTube Music", "play.rectangle.fill", 0xFF0000),
                link("tidal", "Tidal", "waveform.circle", 0x000000),
                link("deezer", "Deezer", "beats.headphones", 0xA238FF),
                link("soundcloud", "SoundCloud", "cloud", 0xFF5500),
            ],
            title: ScreenshotSeeder.heroTrack, artist: ScreenshotSeeder.heroArtist
        )
    }
}

/// Turns `FLACCY_ROUTE` into one screen, so every screen is one launch flag.
/// Optional `FLACCY_ALBUM`, `FLACCY_ARTIST`, `FLACCY_PLAYLIST` and `FLACCY_YEAR`
/// pick which record a detail screen shows. Routes that existed before the tab
/// bar still land on the same screen, inside the tab that owns it; no route at
/// all leaves the app on Home, where it now launches.
@MainActor
enum DemoRouter {

    static func runIfRequested(
        window: UIWindow, tabs: AppTabBarController, player: PlayerContainerViewController
    ) {
        DemoWalk.prepare(window: window, tabs: tabs, player: player)
        guard CommandLine.arguments.contains(ScreenshotSeeder.launchArgument),
              let route = DemoMode.environment["FLACCY_ROUTE"], !route.isEmpty else { return }
        Task {
            switch DemoMode.environment["FLACCY_LANDSCAPE"] {
            case "1": window.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) // duo-audit:ignore DEBUG-only demo flag that rotates the scene for captures
            case "0": window.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) // duo-audit:ignore DEBUG-only demo flag that turns a capture simulator back upright
            default: break
            }
            await waitForLibrary()
            try? await Task.sleep(for: .seconds(0.4))
            if DemoMode.environment["FLACCY_EQ"] == "1" {
                let engine = EqualizerEngine.shared
                engine.isDemoSignal = true
                engine.seedDemo(
                    activeProfileID: EqualizerPresets.id(forKey: "bassBoost"),
                    pretendOutput: EqualizerOutput(id: "wired.headphones", name: String(localized: "Headphones"), kind: .headphones)
                )
            }
            perform(route, window: window, tabs: tabs, player: player)
            switch DemoMode.environment["FLACCY_SIDEBAR"] {
            case "1":
                try? await Task.sleep(for: .seconds(0.4))
                tabs.sidebar.isHidden = false
            case "0":
                try? await Task.sleep(for: .seconds(0.4))
                tabs.sidebar.isHidden = true
            default: break
            }
            if DemoMode.environment["FLACCY_COLUMN"] == "1" {
                try? await Task.sleep(for: .seconds(1.2))
                (tabs.parent as? RootContainerViewController)?.giveColumnTheTurn()
            }
            if DemoMode.environment["FLACCY_SPREAD"] == "1" {
                try? await Task.sleep(for: .seconds(1.6))
                player.toggleFullPlayer()
                if route == "behind-the-song" {
                    player.expandShowingBehindTheSong(card: DemoMode.environment["FLACCY_BEHIND_CARD"].flatMap(BehindTheSongCard.init(rawValue:)))
                }
            }
            if DemoMode.environment["FLACCY_SIDEBAR_LATER"] == "1" {
                try? await Task.sleep(for: .seconds(2.5))
                tabs.sidebar.isHidden = false
            }
            if let later = DemoMode.environment["FLACCY_HIDE_COLUMN_LATER"] {
                try? await Task.sleep(for: .seconds(later == "1" ? 2.5 : Double(later) ?? 2.5))
                PlayerColumnSetting.setShown(false)
            }
            if let scroll = Double(DemoMode.environment["FLACCY_HOME_SCROLL"] ?? "") {
                try? await Task.sleep(for: .seconds(1.2))
                tabs.home.demoScroll(fraction: CGFloat(scroll))
            }
            if DemoMode.environment["FLACCY_PLAYING"] == "1" || route == "home-playing" {
                try? await Task.sleep(for: .seconds(0.6))
                if !AudioPlayer.shared.isPlaying { AudioPlayer.shared.togglePlayPause() }
                await logOncePlaying()
            }
        }
    }

    /// Logs "Demo: playing at <seconds>" once the song is really moving, which can be a second or more after play is
    /// pressed, so a capture can shoot at a chosen second of the song on any device.
    private static func logOncePlaying() async {
        let pressedAt = AudioPlayer.shared.currentTime
        for _ in 0..<50 where AudioPlayer.shared.currentTime < pressedAt + 0.2 {
            try? await Task.sleep(for: .milliseconds(100))
        }
        let seconds = AudioPlayer.shared.currentTime
        MidgarLog.info("Demo: playing at \(String(format: "%.2f", seconds))", category: .playback)
    }

    /// "Late Night Favorites", the smart playlist the captures show, made on first use: the hero artist or anything
    /// ambient from 2020 on, the 25 most played.
    private static func demoSmartPlaylist() -> SmartPlaylistRecord? {
        let name = "Late Night Favorites"
        let db = DatabaseManager.shared
        if let existing = ((try? db.fetchSmartPlaylists()) ?? []).first(where: { $0.name == name }) { return existing }
        let rules = SmartPlaylistRules(
            match: .any,
            conditions: [
                SmartCondition(field: .artist, op: .is, text: ScreenshotSeeder.heroArtist),
                SmartCondition(field: .genre, op: .contains, text: "Ambient"),
                SmartCondition(field: .year, op: .between, number: 2020, upper: 2024),
            ],
            limit: SmartLimit(count: 25, unit: .songs, by: .mostPlayed)
        )
        return try? db.createSmartPlaylist(name: name, rules: rules)
    }

    private static func waitForLibrary() async {
        for _ in 0..<200 {
            let queueReady = DemoMode.environment["FLACCY_NO_QUEUE"] == "1" || AudioPlayer.shared.currentTrack != nil
            if DemoMode.isEmptyLibrary { return }
            if Library.shared.albums.count >= ScreenshotSeeder.catalog.count, queueReady { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private static func destination(for route: String) -> AppTabBarController.Destination {
        switch route {
        case "home", "home-playing", "home-edit", "home-dayone", "home-empty": .home
        case "charts", "chart-share": .recap
        case "search": .search
        case let screen where DiscoverRoutes.isRoute(screen): .discover
        default: .library
        }
    }

    static func perform(
        _ route: String, window: UIWindow, tabs: AppTabBarController, player: PlayerContainerViewController
    ) {
        let env = DemoMode.environment
        let nav = tabs.libraryNavigation
        tabs.show(destination(for: route))
        switch route {
        case "home", "home-playing", "home-dayone", "home-empty", "charts": break
        case "home-edit": tabs.home.presentEditHome()
        case "library", "library-empty":
            tabs.library.select(segment: .albums)
            tabs.library.viewModel.setFilter(.all)
        case "search":
            tabs.search.demoSearch(query: env["FLACCY_QUERY"] ?? "a")
        case "songs": tabs.library.select(segment: .songs)
        case "artists": tabs.library.select(segment: .artists)
        case "genres": tabs.library.select(segment: .genres)
        case "genre":
            let genres = LibraryGenres.items(Library.shared.albums)
            let wanted = env["FLACCY_GENRE"].map(Genres.key)
            guard let genre = genres.first(where: { $0.key == wanted }) ?? genres.max(by: { $0.albumCount < $1.albumCount }) else { return }
            nav.pushViewController(GenreDetailViewController(genreKey: genre.key, name: genre.name), animated: false)
        case "playlists": tabs.library.select(segment: .playlists)
        case "smart-playlists":
            _ = demoSmartPlaylist()
            tabs.library.select(segment: .playlists)
        case "smart-playlist":
            guard let record = demoSmartPlaylist(), let id = record.id else { return }
            nav.pushViewController(SmartPlaylistViewController(playlistID: id, name: record.name), animated: false)
        case "smart-playlist-editor":
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                guard let record = demoSmartPlaylist() else { return }
                var top: UIViewController = tabs
                while let presented = top.presentedViewController { top = presented }
                SmartPlaylistEditorViewController.present(editing: record, from: top)
            }
        case "album":
            let title = env["FLACCY_ALBUM"] ?? ScreenshotSeeder.heroAlbum
            guard let album = Library.shared.albums.first(where: { $0.title == title }) else { return }
            nav.pushViewController(AlbumDetailViewController(album: album), animated: false)
        case "artist":
            let name = env["FLACCY_ARTIST"] ?? ScreenshotSeeder.heroArtist
            nav.pushViewController(ArtistDetailViewController(artist: name), animated: false)
        case "playlist":
            let name = env["FLACCY_PLAYLIST"] ?? "Night Drive"
            guard let playlist = ((try? DatabaseManager.shared.fetchAllPlaylists()) ?? []).first(where: { $0.name == name }),
                  let id = playlist.id else { return }
            nav.pushViewController(PlaylistDetailViewController(playlistId: id, playlistName: name), animated: false)
        case "wantlist": nav.pushViewController(WantlistViewController(), animated: false)
        case let screen where DiscoverRoutes.isRoute(screen): Task { await DiscoverRoutes.show(screen, env["FLACCY_OF"] ?? "", in: tabs) }
        case "year":
            let year = Int(env["FLACCY_YEAR"] ?? "") ?? Calendar.listening.component(.year, from: Date()) - 1
            present(YearInMusicViewController(year: year), from: tabs)
        case "settings": presentSettings(from: tabs)
        case "listening-guide": presentSettings(pushing: ListeningGuideViewController(), from: tabs)
        case "themes": presentSettings(pushing: ThemesViewController(), from: tabs)
        case "recap-notifications": presentSettings(pushing: RecapNotificationsViewController(), from: tabs)
        case "watch-sync": presentSettings(pushing: WatchSyncViewController(), from: tabs)
        case "enrichment": presentSettings(pushing: EnrichmentReportViewController(), from: tabs)
        case "now-playing":
            player.expand()
            if (window.rootViewController as? RootContainerViewController)?.isSplit == true,
               let track = AudioPlayer.shared.currentTrack,
               let album = Library.shared.album(holding: track) {
                nav.pushViewController(AlbumDetailViewController(album: album), animated: false)
            }
        case "now-playing-edit":
            player.expand()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                player.beginActionRowEditing()
            }
        case "remove-local-music":
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                var top: UIViewController = tabs
                while let presented = top.presentedViewController { top = presented }
                RemoveLocalMusicViewController.present(from: top)
            }
        case "song-volume":
            player.expand()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                guard let track = AudioPlayer.shared.currentTrack else { return }
                _ = try? SongVolumeStore.shared.set(35, for: track)
                var top: UIViewController = tabs
                while let presented = top.presentedViewController { top = presented }
                top.present(SongVolumeViewController.makePresented(for: track), animated: false)
            }
        case "track-info", "album-info":
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                guard let album = Library.shared.albums.first(where: { $0.tracks.count > 1 }) ?? Library.shared.albums.first,
                      let track = album.tracks.first
                else { return }
                var top: UIViewController = tabs
                while let presented = top.presentedViewController { top = presented }
                if route == "album-info" {
                    TrackInfoViewController.present(tracks: album.tracks, album: album, from: top)
                } else {
                    TrackInfoViewController.present(tracks: [track], from: top)
                }
            }
        case "queue": player.expandShowingQueue()
        case "play-on":
            PlayOnStage.pose {
                guard env["FLACCY_PLAY_ON_SHEET"] != "0" else {
                    player.expand()
                    return
                }
                player.expandShowingPlayOn()
                guard env["FLACCY_PLAY_ON_SHEET"] == "large" else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
                    var top: UIViewController = tabs
                    while let presented = top.presentedViewController { top = presented }
                    guard let sheet = top.sheetPresentationController else { return }
                    sheet.animateChanges { sheet.selectedDetentIdentifier = .large }
                }
            }
        case "behind-the-song": player.expandShowingBehindTheSong(card: env["FLACCY_BEHIND_CARD"].flatMap(BehindTheSongCard.init(rawValue:)))
        case "lyrics": player.expandShowingLyrics()
        case "chart-share":
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                let kind = env["FLACCY_CHART_KIND"].flatMap(ChartShareKind.init(rawValue:)) ?? .artists
                tabs.recapController.presentChartShare(kind: kind)
            }
        case "lyric-share":
            player.expandShowingLyrics()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                guard let session = LyricShareSession.forCurrentTrack() else { return }
                LyricShareViewController.present(session, from: player)
            }
        case "lyric-meaning":
            player.expandShowingLyrics()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                guard let track = AudioPlayer.shared.currentTrack,
                      let lyrics = LyricsService.shared.cachedLyrics(track: track.title, artist: track.artist)
                else { return }
                var top: UIViewController = tabs
                while let presented = top.presentedViewController { top = presented }
                LyricsMeaningViewController.present(
                    song: MeaningSong(title: track.title, artist: track.artist, album: track.albumTitle),
                    document: lyrics.document, line: env["FLACCY_MEANING_LINE"].flatMap(Int.init), from: top)
                guard env["FLACCY_MEANING_END"] != nil else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
                    let navigation = top.presentedViewController as? UINavigationController
                    (navigation?.viewControllers.first as? LyricsMeaningViewController)?.revealEndForScreenshot()
                }
            }
        case "make-playlist":
            tabs.library.select(segment: .playlists)
            PlaylistMakerViewController.present(from: tabs, request: env["FLACCY_PLAYLIST_REQUEST"])
        case "paywall": PaywallViewController.presentSheet(from: tabs)
        case "equalizer", "equalizer-advanced", "equalizer-presets", "equalizer-outputs", "equalizer-import", "equalizer-describe", "equalizer-preview", "equalizer-preview-cancel":
            player.expand()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { presentEqualizer(route, from: tabs) }
        case "streaming":
            presentSheet(UINavigationController(rootViewController: StreamingLinksViewController(content: DemoMode.fakeShare)), from: tabs)
        case "streaming-library":
            presentSheet(UINavigationController(rootViewController: StreamingLinksViewController(content: DemoMode.libraryShare)), from: tabs)
        case "server-setup":
            presentSheet(UINavigationController(rootViewController: ServerSetupGuideViewController()), from: tabs)
        case "computer-guide":
            presentSheet(UINavigationController(rootViewController: ComputerTransferGuideViewController()), from: tabs)
        case "import-help", "import-help-formats", "import-help-zip", "import-help-space", "import-help-failed":
            tabs.present(ImportHelpViewController.sheet(report: demoImportReport(route), offersSample: true) { _ in }, animated: false)
        default: performFurther(route, tabs: tabs)
        }
        scrollSheetIfAsked(over: tabs)
    }

    /// `FLACCY_SHEET_SCROLL=<0…1>` scrolls the first scroll view of the sheet on top to that share of its length, so a
    /// capture can show the lower part of any sheet route.
    private static func scrollSheetIfAsked(over presenter: UIViewController) {
        guard let fraction = Double(DemoMode.environment["FLACCY_SHEET_SCROLL"] ?? "") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            var top = presenter
            while let presented = top.presentedViewController { top = presented }
            var queue: [UIView] = [top.view]
            while !queue.isEmpty {
                let view = queue.removeFirst()
                if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height {
                    let inset = scroll.adjustedContentInset
                    let end = scroll.contentSize.height + inset.bottom - scroll.bounds.height
                    let start = -inset.top
                    scroll.setContentOffset(CGPoint(x: 0, y: start + (end - start) * CGFloat(fraction)), animated: false)
                    return
                }
                queue.append(contentsOf: view.subviews)
            }
        }
    }

    /// Seeds a fictional listening history for the equalizer and shows one of its screens
    /// over whatever is on top, the way a person would open it from Now Playing.
    private static func presentEqualizer(_ route: String, from presenter: UIViewController) {
        let engine = EqualizerEngine.shared
        engine.start()
        engine.isDemoSignal = true
        let isPreview = route.hasPrefix("equalizer-preview")
        let isSimple = route == "equalizer" || isPreview
        engine.seedDemo(
            activeProfileID: isPreview ? EqualizerPresets.id(forKey: "rock") : (isSimple ? EqualizerPresets.id(forKey: "bassBoost") : "demo.warm"),
            pretendOutput: isSimple
                ? EqualizerOutput(id: "wired.headphones", name: String(localized: "Headphones"), kind: .headphones)
                : EqualizerOutput(id: "bluetooth.demo", name: "AirPods Pro", kind: .bluetooth)
        )
        let controller = EqualizerViewController.makePresented()
        var top: UIViewController = presenter
        while let presented = top.presentedViewController { top = presented }
        top.present(controller, animated: false)
        let accent = EqualizerTheme.fallbackAccent
        switch route {
        case "equalizer-presets": controller.pushViewController(EqualizerPresetsViewController(startingOn: .presets, accent: accent), animated: false)
        case "equalizer-outputs": controller.pushViewController(EqualizerPresetsViewController(startingOn: .outputs, accent: accent), animated: false)
        case "equalizer-import": controller.pushViewController(EqualizerImportViewController(accent: accent, initialText: EqualizerShots.importSample), animated: false)
        case "equalizer-describe":
            let describe = EqualizerDescribeViewController(accent: accent)
            controller.pushViewController(describe, animated: false)
            let environment = ProcessInfo.processInfo.environment
            if let sentence = environment["FLACCY_EQ_SENTENCE"] { describe.ask(sentence) }
            guard environment["FLACCY_EQ_END"] != nil else { break }
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { describe.revealEndForScreenshot() }
        case "equalizer-preview", "equalizer-preview-cancel":
            let screen = controller.viewControllers.first as? EqualizerViewController
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                screen?.showAuditionForScreenshot(presetKey: "bassBoost", cancelling: route == "equalizer-preview-cancel")
            }
        default:
            guard ProcessInfo.processInfo.environment["FLACCY_EQ_END"] != nil, let screen = controller.viewControllers.first as? EqualizerViewController else { break }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                screen.scroll.setContentOffset(CGPoint(x: 0, y: max(screen.scroll.contentSize.height - screen.scroll.bounds.height, 0)), animated: false)
            }
        }
    }

    private static func present(_ controller: UIViewController, from presenter: UIViewController) {
        presenter.present(controller, animated: false)
    }

    /// The sentence a real pick would have produced, so the help is captured with the copy people see.
    private static func demoImportReport(_ route: String) -> ImportOutcomeCopy.Report? {
        switch route {
        case "import-help-formats":
            ImportOutcomeCopy.report(LibraryImportOutcome(imported: 0, skipped: 0, failed: 0, unplayable: ["ape": 12, "wma": 2]))
        case "import-help-zip":
            ImportOutcomeCopy.report(LibraryImportOutcome(imported: 0, skipped: 0, failed: 0, archives: 1))
        case "import-help-space":
            ImportOutcomeCopy.report(LibraryImportOutcome(
                imported: 0, skipped: 0, failed: 0, shortfall: StorageShortfall(needed: 82_400_000_000, available: 6_100_000_000)
            ))
        case "import-help-failed":
            ImportOutcomeCopy.report(LibraryImportOutcome(imported: 0, skipped: 0, failed: 12, failure: .unreachable))
        default:
            nil
        }
    }

    private static func presentSheet(_ controller: UINavigationController, from presenter: UIViewController) {
        controller.modalPresentationStyle = .pageSheet
        presenter.present(controller, animated: false)
    }

    /// Settings as a sheet, on the page `name` stands for (`appearance`, `library`, `servers`, …; `FLACCY_SETTINGS_PAGE`
    /// says it for a launch) when there is one, then on `next` when there is one; `FLACCY_SETTINGS_SCROLL=bottom`
    /// scrolls the page on top to its end.
    static func presentSettings(
        on name: String? = DemoMode.environment["FLACCY_SETTINGS_PAGE"], pushing next: UIViewController? = nil,
        from presenter: UIViewController
    ) {
        let root = SettingsViewController()
        let settings = UINavigationController(rootViewController: root)
        presentSheet(settings, from: presenter)
        if let name, !name.isEmpty,
           let page = SettingsViewController.Page.allCases.first(where: { "\($0)".lowercased() == name.lowercased() }),
           page != .root {
            root.loadViewIfNeeded()
            root.open(page)
        }
        if let next { settings.pushViewController(next, animated: false) }
        if DemoMode.environment["FLACCY_SETTINGS_SCROLL"] == "bottom" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                guard let table = (settings.topViewController as? UITableViewController)?.tableView else { return }
                let bottom = CGPoint(x: 0, y: max(-table.adjustedContentInset.top, table.contentSize.height - table.bounds.height + table.adjustedContentInset.bottom))
                table.setContentOffset(bottom, animated: false)
            }
        }
    }
}
#endif
