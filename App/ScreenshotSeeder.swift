import MidgarCore
#if DEBUG && (targetEnvironment(simulator) || os(macOS))
import CoreGraphics
import FlaccyCore
import Foundation

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Populates the Simulator with an entirely fictional demo library — invented
/// artists, albums, tracks, and original procedurally-generated cover art — so
/// App Store screenshots never depict third-party copyrighted material.
/// Activated only when the app is launched with `--seed-screenshots`, and only
/// on the Simulator. Real devices and store builds are never touched.
enum ScreenshotSeeder {

    static let launchArgument = "--seed-screenshots"

    /// True for a screenshot launch, whose fictional catalog has nothing to
    /// enrich and whose captures must not show a background job counting down.
    nonisolated static var isActive: Bool {
        CommandLine.arguments.contains("--seed-screenshots")
    }

    /// Seeds the library but not the listening history, for a Home with nothing played yet.
    static let noHistoryArgument = "--no-history"

    /// Credits the hero song to two artists while its album stays under the first, as many soundtracks and duets are
    /// tagged. Never on for a screenshot.
    static let collaborationArgument = "--seed-collaboration"

    private static func performers(of track: DemoTrack, on album: DemoAlbum) -> String {
        let isShared = track.title == heroTrack && CommandLine.arguments.contains(collaborationArgument)
        return isShared ? "\(album.artist) & Marisol Vane" : album.artist
    }

    /// Captures the once-per-library Debut. It re-runs the fictional seed and
    /// then clears `libraryDebut`, so the showpiece is presentable again on a
    /// simulator that has already been through it. Nothing here ever reads a
    /// real library: an App Store frame of somebody's actual record collection
    /// is a licensing problem, not a design decision.
    static let debutArgument = "--debut"

    static var isDebutRoute: Bool {
        CommandLine.arguments.contains(launchArgument)
            && (CommandLine.arguments.contains(debutArgument) || ProcessInfo.processInfo.environment["FLACCY_DEBUT"] == "1")
    }

    static func seedIfRequested() {
        guard CommandLine.arguments.contains(launchArgument) else { return }
        seed()
        guard isDebutRoute else { return }
        do {
            try DatabaseManager.shared.clearLibraryDebut()
            MidgarLog.info("Screenshot seed: debut cleared, ready to replay", category: .content)
        } catch {
            MidgarLog.error("Screenshot seed: debut not cleared: \(error.localizedDescription)", category: .database)
        }
    }

    /// Act I, frozen at 62%: far enough in for the mosaic to be dense and the
    /// tallies to read as a real library, early enough that the hairline is
    /// visibly unfinished. `readingTags` owns 0.18…0.85, so 0.62 is 65.7%
    /// through the phase and the file counter is derived from that rather than
    /// invented, which keeps the caption and the bar telling the same story.
    static let scriptedLoadFraction = 0.62

    static var scriptedLoadProgress: LibraryLoadProgress {
        let total = catalog.reduce(0) { $0 + $1.tracks.count }
        let within = (scriptedLoadFraction - LibraryLoadPhase.readingTags.start)
            / LibraryLoadPhase.readingTags.weight
        let completed = Int((Double(total) * within).rounded())
        return LibraryLoadProgress(
            phase: .readingTags,
            completed: completed,
            total: total,
            filesFound: total,
            tracksIndexed: completed,
            albumsBuilt: 0
        )
    }

    /// Act II's countdown, mid-drain: enough left to be counting, enough done
    /// for the ambient surface to have earned its place.
    static var scriptedJobProgress: EnrichmentJobProgress {
        EnrichmentJobProgress(
            activity: .running,
            scope: .album,
            remaining: 12,
            completedThisRun: catalog.count - 12,
            exhausted: 0,
            currentTitle: heroAlbum,
            startedAt: Date().addingTimeInterval(-42)
        )
    }

    /// Act III's card, computed from the fictional catalog so every figure on
    /// the marketing frame is one the seeded database can actually produce.
    static var scriptedDebutSummary: LibraryDebutSummary {
        let tracks = catalog.flatMap { album in album.tracks.map { (album, $0) } }
        let lossless = tracks.filter { $0.0.bitDepth >= 24 }.count
        let duration = tracks.reduce(0.0) { $0 + $1.1.duration }
        let bitrate = tracks.reduce(0) { $0 + $1.0.bitDepth * $1.0.sampleRate * 2 / 1000 }
        return LibraryDebutSummary(
            trackCount: tracks.count,
            albumCount: catalog.count,
            artistCount: Set(catalog.map(\.artist)).count,
            coversResolved: catalog.count,
            albumsDated: catalog.count,
            aiCleanedTracks: Int(Double(tracks.count) * 0.49),
            losslessTrackCount: lossless,
            averageBitrate: tracks.isEmpty ? 0 : bitrate / tracks.count,
            totalDurationSeconds: duration,
            completedAt: Date()
        )
    }

    private static func seed() {
        let db = DatabaseManager.shared
        #if os(iOS)
        DemoMode.eraseIfStale(db)
        defer {
            DemoMode.applyPlaybackState()
            DemoMode.primeCaches()
        }
        #endif
        guard (try? db.fetchAllTrackRelativePaths())?.isEmpty ?? true else { return }
        #if os(iOS)
        if DemoMode.isEmptyLibrary { return }
        #endif

        let documents = LibraryPaths.root
        writeAudioFiles(for: catalog, in: documents)
        insertTracks(for: catalog, db: db)
        insertAlbumInfo(for: catalog, db: db)
        let wantsNoHistory = CommandLine.arguments.contains(noHistoryArgument)
            || ProcessInfo.processInfo.environment["FLACCY_ROUTE"] == "home-dayone"
        if !wantsNoHistory {
            insertScrobbles(for: catalog, db: db)
        }
        insertLyrics(db: db)
        #if os(iOS)
        DemoMode.seedSupplements(db: db)
        #else
        WantlistDemo.seed(db: db)
        #endif
        MidgarLog.info("Screenshot seed complete: \(catalog.count) albums", category: .content)
    }

    struct DemoTrack {
        let number: Int
        let title: String
        let duration: Double
        let loved: Bool
    }

    struct DemoAlbum {
        let artist: String
        let title: String
        let year: String
        let genre: String
        let bitDepth: Int
        let sampleRate: Int
        let top: CGColor
        let bottom: CGColor
        let accent: CGColor
        let motif: Int
        let tracks: [DemoTrack]
        var codec: String = "FLAC"
    }

    static func rgb(_ hex: UInt32) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    static func track(_ n: Int, _ t: String, _ d: Double, loved: Bool = false) -> DemoTrack {
        DemoTrack(number: n, title: t, duration: d, loved: loved)
    }

    static let heroArtist = "Meridian Wolde"
    static let heroAlbum = "Parallax Hours"
    static let heroTrack = "Slow Machine"
    /// The song of the same album whose words nobody timed.
    static let untimedTrack = "Ghost Harbor"

    static let catalog: [DemoAlbum] = [
        DemoAlbum(artist: heroArtist, title: heroAlbum, year: "2023", genre: "Progressive",
                  bitDepth: 24, sampleRate: 96000, top: rgb(0x2B1A46), bottom: rgb(0x0C0714), accent: rgb(0xFF6B9D), motif: 0,
                  tracks: [track(1, "Cirrus", 224), track(2, heroTrack, 372, loved: true), track(3, untimedTrack, 287),
                           track(4, "The Long Way Down", 341), track(5, "Undertow", 259, loved: true), track(6, "Parallax", 405),
                           track(7, "Perihelion Waltz", 201), track(8, "Low Orbit", 163), track(9, "Afterlight", 176)]),
        DemoAlbum(artist: "Kestrel Vale", title: "Aurorae", year: "2024", genre: "Ambient",
                  bitDepth: 24, sampleRate: 48000, top: rgb(0x0E3B4A), bottom: rgb(0x061318), accent: rgb(0x6FE3C8), motif: 4,
                  tracks: [track(1, "Glass Horizon", 312, loved: true), track(2, "Polar Light", 268), track(3, "Ice Cartography", 349),
                           track(4, "Northern Hush", 401), track(5, "Slow Aurora", 233)]),
        DemoAlbum(artist: "Novaeu", title: "Paper Cities", year: "2022", genre: "Indie",
                  bitDepth: 16, sampleRate: 44100, top: rgb(0x4A2C12), bottom: rgb(0x140A05), accent: rgb(0xFFB24A), motif: 1,
                  tracks: [track(1, "Neon Rain", 214), track(2, "Tin Rooftops", 198, loved: true), track(3, "Paper Cities", 247),
                           track(4, "Streetlight Choir", 231), track(5, "Low Tide", 262)]),
        DemoAlbum(artist: "The Hollowmen", title: "Ravine", year: "2021", genre: "Post-Rock",
                  bitDepth: 24, sampleRate: 96000, top: rgb(0x1F2C2E), bottom: rgb(0x080D0E), accent: rgb(0x9AE6B4), motif: 3,
                  tracks: [track(1, "Undertow", 386), track(2, "Ravine", 452, loved: true), track(3, "Scree", 298),
                           track(4, "Cairn", 371)]),
        DemoAlbum(artist: "Marisol Vane", title: "Ember & Ash", year: "2020", genre: "Soul",
                  bitDepth: 16, sampleRate: 44100, top: rgb(0x45162A), bottom: rgb(0x14060C), accent: rgb(0xFF8FA3), motif: 5,
                  tracks: [track(1, "Ember", 241, loved: true), track(2, "Ash", 268), track(3, "Copper Light", 224),
                           track(4, "Slow Burn", 292), track(5, "Afterglow", 257)]),
        DemoAlbum(artist: "Cobalt Fields", title: "Signal Bloom", year: "2024", genre: "Electronic",
                  bitDepth: 24, sampleRate: 48000, top: rgb(0x14235C), bottom: rgb(0x060A18), accent: rgb(0x5FA8FF), motif: 2,
                  tracks: [track(1, "Signal Bloom", 305), track(2, "Static Garden", 278, loved: true), track(3, "Lowband", 246),
                           track(4, "Nightshift", 331), track(5, "Carrier", 289)]),
        DemoAlbum(artist: "Ashgrove", title: "Lantern Year", year: "2019", genre: "Folk",
                  bitDepth: 16, sampleRate: 44100, top: rgb(0x3A2E14), bottom: rgb(0x110D06), accent: rgb(0xE6C36F), motif: 7,
                  tracks: [track(1, "Lantern Year", 223), track(2, "Threshing Song", 254, loved: true), track(3, "Hollow Oak", 211),
                           track(4, "Winterfold", 276)]),
        DemoAlbum(artist: "Virelle", title: "Cassini", year: "2023", genre: "Dream Pop",
                  bitDepth: 24, sampleRate: 48000, top: rgb(0x2E1550), bottom: rgb(0x0B0518), accent: rgb(0xC79BFF), motif: 6,
                  tracks: [track(1, "Cassini", 258), track(2, "Saturn Blue", 271, loved: true), track(3, "Ring Divide", 234),
                           track(4, "Titan", 299), track(5, "Slow Orbit", 246)]),
        DemoAlbum(artist: "Monsoon Atlas", title: "Tradewinds", year: "2022", genre: "Jazz",
                  bitDepth: 24, sampleRate: 96000, top: rgb(0x123A2E), bottom: rgb(0x05120D), accent: rgb(0x8FE6C0), motif: 8,
                  tracks: [track(1, "Tradewinds", 364, loved: true), track(2, "Harbor Master", 298), track(3, "Doldrums", 412),
                           track(4, "Monsoon", 337)]),
        DemoAlbum(artist: "Solveig", title: "Midnatt", year: "2024", genre: "Nordic",
                  bitDepth: 24, sampleRate: 48000, top: rgb(0x1A2740), bottom: rgb(0x070A12), accent: rgb(0x7FB8FF), motif: 9,
                  tracks: [track(1, "Midnatt", 287, loved: true), track(2, "Fjord", 246), track(3, "Snødrift", 268),
                           track(4, "Nordlys", 321), track(5, "Stilla", 234)]),
        DemoAlbum(artist: heroArtist, title: "Field Lines", year: "2021", genre: "Progressive",
                  bitDepth: 24, sampleRate: 96000, top: rgb(0x1B2E46), bottom: rgb(0x090E16), accent: rgb(0x7FA6FF), motif: 2,
                  tracks: [track(1, "Field Lines", 298, loved: true), track(2, "Magnet School", 331), track(3, "Solenoid", 276),
                           track(4, "Night Arithmetic", 402), track(5, "Iron Filings", 254)]),
        DemoAlbum(artist: "Kestrel Vale", title: "Overwinter", year: "2021", genre: "Ambient",
                  bitDepth: 24, sampleRate: 48000, top: rgb(0x123640), bottom: rgb(0x05131A), accent: rgb(0x74D8E6), motif: 4,
                  tracks: [track(1, "Overwinter", 344, loved: true), track(2, "Firn", 289), track(3, "Snowline", 372),
                           track(4, "Polar Low", 231)]),
        DemoAlbum(artist: "Marisol Vane", title: "Velvet Arithmetic", year: "2023", genre: "Soul",
                  bitDepth: 24, sampleRate: 48000, top: rgb(0x3E1230), bottom: rgb(0x12050D), accent: rgb(0xFF9EC4), motif: 5,
                  tracks: [track(1, "Velvet Arithmetic", 263, loved: true), track(2, "Two of Cups", 241), track(3, "Slow Divide", 288),
                           track(4, "Gold Leaf", 274), track(5, "Small Hours", 302)]),
        DemoAlbum(artist: "Novaeu", title: "Statuary", year: "2024", genre: "Indie",
                  bitDepth: 16, sampleRate: 44100, top: rgb(0x40320F), bottom: rgb(0x140F05), accent: rgb(0xF2C25A), motif: 1,
                  tracks: [track(1, "Statuary", 219), track(2, "Colonnade", 234, loved: true), track(3, "Fold", 208),
                           track(4, "Plinth", 245), track(5, "Origami Streets", 226)]),
        DemoAlbum(artist: "The Hollowmen", title: "Vantablack Sun", year: "2024", genre: "Post-Rock",
                  bitDepth: 24, sampleRate: 96000, top: rgb(0x172224), bottom: rgb(0x070B0C), accent: rgb(0x86D9C6), motif: 3,
                  tracks: [track(1, "Vantablack Sun", 421, loved: true), track(2, "Afterimage", 353), track(3, "Heliopause", 398),
                           track(4, "Penumbra", 312)]),
        DemoAlbum(artist: "Halden Reef", title: "Tidal Glass", year: "2023", genre: "Ambient",
                  bitDepth: 24, sampleRate: 96000, top: rgb(0x0C333A), bottom: rgb(0x041114), accent: rgb(0x63E0D0), motif: 8,
                  tracks: [track(1, "Tidal Glass", 356, loved: true), track(2, "Neap", 278), track(3, "Springtide", 341),
                           track(4, "Estuary", 299), track(5, "Slack Water", 264)]),
        DemoAlbum(artist: "Corvid and Crane", title: "Ledger of Small Hours", year: "2022", genre: "Folk",
                  bitDepth: 16, sampleRate: 44100, top: rgb(0x352A16), bottom: rgb(0x100C06), accent: rgb(0xDDBE76), motif: 7,
                  tracks: [track(1, "Ledger", 232), track(2, "Magpie Song", 258, loved: true), track(3, "Rooksmoor", 214),
                           track(4, "Tallow Light", 271)]),
        DemoAlbum(artist: "Ptolemy Sound", title: "Almagest", year: "2024", genre: "Electronic",
                  bitDepth: 24, sampleRate: 48000, top: rgb(0x151E5A), bottom: rgb(0x060916), accent: rgb(0x6E9BFF), motif: 2,
                  tracks: [track(1, "Almagest", 312, loved: true), track(2, "Epicycle", 287), track(3, "Retrograde", 264),
                           track(4, "Deferent", 331), track(5, "Zenith", 248)]),
        DemoAlbum(artist: "Aster Bloom", title: "Greenhouse Hymns", year: "2023", genre: "Dream Pop",
                  bitDepth: 24, sampleRate: 48000, top: rgb(0x2A1748), bottom: rgb(0x0A0517), accent: rgb(0xCF9CFF), motif: 6,
                  tracks: [track(1, "Greenhouse Hymns", 251, loved: true), track(2, "Peony", 268), track(3, "Terrarium", 239),
                           track(4, "Chlorophyll", 292), track(5, "Slow Bloom", 244)]),
        DemoAlbum(artist: "Bright Antares", title: "Southern Cross", year: "2021", genre: "Jazz",
                  bitDepth: 24, sampleRate: 96000, top: rgb(0x103628), bottom: rgb(0x05120C), accent: rgb(0x93E6B6), motif: 0,
                  tracks: [track(1, "Southern Cross", 372, loved: true), track(2, "Coalsack", 314), track(3, "Acrux", 398),
                           track(4, "Meridian", 341)]),
        DemoAlbum(artist: "Odessa Grey", title: "Saltwater Gospel", year: "2022", genre: "Soul",
                  bitDepth: 16, sampleRate: 44100, top: rgb(0x431A28), bottom: rgb(0x13070B), accent: rgb(0xFF93A8), motif: 5,
                  tracks: [track(1, "Saltwater Gospel", 274, loved: true), track(2, "Brine", 248), track(3, "Harbor Lantern", 291),
                           track(4, "Undertow Choir", 263), track(5, "Low Country", 236)]),
        DemoAlbum(artist: "Cobalt Fields", title: "Nightglow", year: "2020", genre: "Electronic",
                  bitDepth: 24, sampleRate: 48000, top: rgb(0x101E52), bottom: rgb(0x05091A), accent: rgb(0x5AA0FF), motif: 2,
                  tracks: [track(1, "Nightglow", 298), track(2, "Phosphor", 271, loved: true), track(3, "Halogen", 254),
                           track(4, "Sodium Lamp", 319)]),
        DemoAlbum(artist: "Fenwick Lyle", title: "Radio Silence", year: "2023", genre: "Indie",
                  bitDepth: 16, sampleRate: 44100, top: rgb(0x3C2A12), bottom: rgb(0x120C05), accent: rgb(0xF0BE63), motif: 1,
                  tracks: [track(1, "Radio Silence", 227, loved: true), track(2, "Shortwave", 241), track(3, "Dead Air", 213),
                           track(4, "Carrier Tone", 258), track(5, "Static Bloom", 234)]),
        DemoAlbum(artist: "Selkie", title: "Longshore Drift", year: "2024", genre: "Folk",
                  bitDepth: 24, sampleRate: 48000, top: rgb(0x123640), bottom: rgb(0x050F14), accent: rgb(0x7FD6C4), motif: 4,
                  tracks: [track(1, "Longshore Drift", 269, loved: true), track(2, "Sealskin", 244), track(3, "Foreshore", 288),
                           track(4, "Grey Seal", 231)]),
        DemoAlbum(artist: "Orchestra of the Nine Lanterns", title: "Études for Rain, Wire and Distant Trains (Expanded Edition)",
                  year: "2022", genre: "Classical", bitDepth: 24, sampleRate: 96000, top: rgb(0x2A2A2E), bottom: rgb(0x0A0A0C),
                  accent: rgb(0xD9D2C0), motif: 9,
                  tracks: [track(1, "Étude No. 1 for Rain on Zinc", 412, loved: true), track(2, "Étude No. 2 for Telegraph Wire", 366),
                           track(3, "Étude No. 3 for Distant Trains", 497), track(4, "Interlude, Station Clock", 128)]),
        DemoAlbum(artist: "Novaeu", title: "Tin Rooftops EP", year: "2022", genre: "Indie", bitDepth: 16, sampleRate: 44100,
                  top: rgb(0x40320F), bottom: rgb(0x140F05), accent: rgb(0xF2C25A), motif: 1,
                  tracks: [track(1, "Tin Rooftops", 198), track(2, "Neon Rain (Demo)", 205), track(3, "Low Tide (Demo)", 233)],
                  codec: "MP3"),
        DemoAlbum(artist: "Marisol Vane", title: "Slow Burn Sessions", year: "2019", genre: "Soul", bitDepth: 16, sampleRate: 44100,
                  top: rgb(0x45162A), bottom: rgb(0x14060C), accent: rgb(0xFF8FA3), motif: 5,
                  tracks: [track(1, "Slow Burn (Session)", 281), track(2, "Copper Light (Session)", 236), track(3, "Ash (Session)", 259)],
                  codec: "AAC"),
    ]

    static func relativePath(album: DemoAlbum, track: DemoTrack) -> String {
        let name = String(format: "%02d - %@", track.number, track.title)
        return "\(album.artist)/\(album.title)/\(name).wav"
    }

    private static func writeAudioFiles(for albums: [DemoAlbum], in documents: URL) {
        let fm = FileManager.default
        var frequencyStep = 0
        for album in albums {
            for track in album.tracks {
                let fileURL = documents.appendingPathComponent(relativePath(album: album, track: track))
                try? fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                let frequency = 196.0 * pow(2.0, Double(frequencyStep % 12) / 12.0)
                frequencyStep += 1
                let data = makeWAV(frequency: frequency, seconds: track.duration)
                try? data.write(to: fileURL)
            }
        }
    }

    private static func insertTracks(for albums: [DemoAlbum], db: DatabaseManager) {
        let now = Date()
        for album in albums {
            for track in album.tracks {
                let path = relativePath(album: album, track: track)
                let plays = playCount(album: album, track: track)
                let record = TrackRecord(
                    fileURL: path,
                    title: track.title,
                    artist: performers(of: track, on: album),
                    albumTitle: album.title,
                    albumArtist: album.artist,
                    trackNumber: track.number,
                    duration: track.duration,
                    artworkData: nil,
                    lastFMArtworkURL: nil,
                    musicBrainzID: nil,
                    albumMusicBrainzID: nil,
                    dateAdded: now.addingTimeInterval(-Double(album.year.hashValue % 3600)),
                    lastPlayed: plays > 0 ? now.addingTimeInterval(-Double((track.title.count * 3600))) : nil,
                    playCount: plays,
                    aiAnalyzed: true,
                    analysisAttemptedAt: now,
                    codec: album.codec,
                    bitDepth: album.bitDepth,
                    sampleRate: album.sampleRate,
                    channels: 2,
                    loved: track.loved,
                    lovedPendingOp: nil
                )
                _ = try? db.insertTrack(record)
            }
        }
    }

    private static func insertAlbumInfo(for albums: [DemoAlbum], db: DatabaseManager) {
        let now = Date()
        for album in albums {
            let art = CoverArtRenderer.render(album)
            do {
                var info = try db.fetchOrCreateAlbumInfo(title: album.title, artist: album.artist)
                info.coverArtData = art
                info.year = album.year
                info.genre = album.genre
                info.lastFetched = now
                try db.updateAlbumInfo(info)
            } catch {
                MidgarLog.error("Seed album info failed: \(error.localizedDescription)", category: .database)
            }
        }
    }

    /// Deterministic per-track play weight so top lists and the persona read as a
    /// real listening year without any randomness (unavailable on a fresh sim run).
    static func playCount(album: DemoAlbum, track: DemoTrack) -> Int {
        var weight = (abs(track.title.hashValue) % 9) + 1
        if album.artist == heroArtist { weight += 14 }
        if track.title == heroTrack { weight += 22 }
        if track.loved { weight += 6 }
        return weight
    }

    private static func insertScrobbles(for albums: [DemoAlbum], db: DatabaseManager) {
        let calendar = Calendar(identifier: .gregorian)
        guard let yearStart = calendar.date(from: DateComponents(year: 2025, month: 1, day: 1)) else { return }

        var records: [(album: DemoAlbum, track: DemoTrack)] = []
        for album in albums {
            for track in album.tracks {
                for _ in 0..<playCount(album: album, track: track) { records.append((album, track)) }
            }
        }

        var index = 0
        for entry in records {
            let dayOffset = (index * 149) % 540
            let lateNight = index % 4 == 0
            let hour = lateNight ? (index % 6) : (9 + (index % 13))
            let minute = (index * 17) % 60
            let base = calendar.date(byAdding: .day, value: dayOffset, to: yearStart) ?? yearStart
            let timestamp = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base) ?? base
            index += 1
            let scrobble = ScrobbleRecord(
                trackTitle: entry.track.title,
                artist: entry.album.artist,
                albumTitle: entry.album.title,
                timestamp: timestamp,
                duration: Int(entry.track.duration),
                submitted: true
            )
            try? db.insertScrobble(scrobble)
        }
    }

    private static func insertLyrics(db: DatabaseManager) {
        let synced = """
        [00:11.40]<00:11.40>Headlights <00:12.65>bleed <00:13.36>across <00:14.18>the <00:14.67>ceiling<00:15.60>
        [00:15.90]<00:15.90>I <00:16.17>count <00:16.87>the <00:17.35>seconds <00:18.26>like <00:18.85>they <00:19.44>owe <00:19.92>me<00:20.30>
        [00:20.60]<00:20.60>A <00:20.87>slow <00:21.47>machine <00:22.39>that <00:22.99>keeps <00:23.70>on <00:24.08>turning<00:25.00>
        [00:25.30]<00:25.30>Warm <00:25.99>hum <00:26.55>of <00:26.98>everything <00:28.42>you <00:28.98>told <00:29.66>me<00:30.10>
        [00:33.10]<00:33.10>So <00:33.56>let <00:34.15>it <00:34.61>idle, <00:35.46>let <00:36.06>it <00:36.51>wander<00:37.50>
        [00:37.80]<00:37.80>The <00:38.40>engine <00:39.40>of <00:39.87>a <00:40.20>quiet <00:41.07>morning<00:42.20>
        [00:42.50]<00:42.50>We <00:42.74>are <00:43.05>the <00:43.36>miles <00:43.81>we <00:44.06>never <00:44.50>squandered<00:45.30>
        [00:45.60]<00:45.60>The <00:46.48>long <00:47.55>road <00:48.63>learning <00:50.48>how <00:51.36>to <00:52.04>hold <00:53.12>me<00:53.80>
        [00:55.00]<00:55.00>Slow <00:55.69>machine, <00:56.89>keep <00:57.58>the <00:58.14>light <00:58.96>on<00:59.40>
        [00:59.70]<00:59.70>Slow <01:00.52>machine, <01:01.94>don't <01:02.91>let <01:03.58>go<01:04.10>
        [01:04.40]<01:04.40>Every <01:05.44>ending <01:06.64>is <01:07.20>a <01:07.60>corner<01:08.80>
        [01:09.10]<01:09.10>Every <01:09.95>corner, <01:11.05>somewhere <01:12.42>warmer<01:13.40>
        """
        let record = LyricsRecord(
            trackTitle: heroTrack,
            artist: heroArtist,
            syncedLyrics: synced,
            plainLyrics: nil,
            instrumental: false,
            fetchedAt: Date(),
            revision: LyricsResolution.revision
        )
        try? db.saveLyrics(record)
        try? db.saveLyrics(LyricsRecord(
            trackTitle: untimedTrack, artist: heroArtist, syncedLyrics: nil, plainLyrics: untimedWords,
            instrumental: false, fetchedAt: Date(), revision: LyricsResolution.revision
        ))
    }

    private static let untimedWords = """
        Nobody told the harbor it was winter, so it carried on and carried us
        Every lamp along the water had a name we never learned
        You said the fog was only someone breathing
        I said it sounded like the engines coming home

        Ghost harbor, leave a window open
        Ghost harbor, leave a rope along the pier
        We were only ever passing through the weather
        With a paper map and nothing left to steer

        There's a ledger in the office by the breakwater
        With a line for every boat that didn't wait
        And the ink has run to something like a coastline
        And the coastline runs to something like a gate

        Ghost harbor, leave a window open
        Ghost harbor, let the radio talk low
        We were only ever counting down the hours
        Till the tide remembered which way it should go

        So the gulls hold up the morning by the corners
        And the cranes let down the evening on a line
        If you find the light still burning in the kitchen
        It was yours before it ever looked like mine
        """

    static func makeWAV(frequency: Double, seconds: Double, sampleRate: Double = 1_000) -> Data {
        let frameCount = Int(seconds * sampleRate)
        var samples = [Int16](repeating: 0, count: frameCount)
        let amplitude = 0.2 * Double(Int16.max)
        let fade = Int(sampleRate * 0.05)
        for i in 0..<frameCount {
            let theta = 2.0 * Double.pi * frequency * Double(i) / sampleRate
            var value = sin(theta) * amplitude
            if i < fade { value *= Double(i) / Double(fade) }
            if i > frameCount - fade { value *= Double(frameCount - i) / Double(fade) }
            samples[i] = Int16(value)
        }
        let byteRate = Int(sampleRate) * 2
        let dataBytes = samples.withUnsafeBytes { Data($0) }
        var wav = Data()
        func append(_ s: String) { wav.append(contentsOf: s.utf8) }
        func u32(_ v: UInt32) { var x = v.littleEndian; wav.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; wav.append(Data(bytes: &x, count: 2)) }
        append("RIFF"); u32(UInt32(36 + dataBytes.count)); append("WAVE")
        append("fmt "); u32(16); u16(1); u16(1); u32(UInt32(sampleRate)); u32(UInt32(byteRate)); u16(2); u16(16)
        append("data"); u32(UInt32(dataBytes.count)); wav.append(dataBytes)
        return wav
    }
}

/// Renders original, abstract album covers from a palette + motif index. Nothing
/// here reproduces or references any real-world artwork.
enum CoverArtRenderer {

    static func render(_ album: ScreenshotSeeder.DemoAlbum) -> Data? {
        let size = 1000
        guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let s = CGFloat(size)
        let bg = CGGradient(colorsSpace: nil, colors: [album.top, album.bottom] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])
        drawMotif(album.motif, in: ctx, size: s, accent: album.accent)
        drawVignette(in: ctx, size: s)
        guard let image = ctx.makeImage() else { return nil }
        return PlatformImage(cgImage: image).jpegData(compressionQuality: 0.9)
    }

    private static func drawMotif(_ motif: Int, in ctx: CGContext, size s: CGFloat, accent: CGColor) {
        ctx.saveGState()
        ctx.setStrokeColor(accent)
        ctx.setFillColor(accent)
        switch motif {
        case 0:
            ctx.setLineWidth(6)
            for i in 0..<9 {
                let r = s * 0.09 * CGFloat(i + 1)
                ctx.setAlpha(0.8 - CGFloat(i) * 0.07)
                ctx.strokeEllipse(in: CGRect(x: s * 0.62 - r, y: s * 0.7 - r, width: r * 2, height: r * 2))
            }
        case 1:
            ctx.setLineWidth(s * 0.045)
            for i in 0..<7 {
                ctx.setAlpha(0.5 - CGFloat(i) * 0.05)
                let offset = CGFloat(i) * s * 0.14 - s * 0.2
                ctx.move(to: CGPoint(x: offset, y: 0)); ctx.addLine(to: CGPoint(x: offset + s, y: s)); ctx.strokePath()
            }
        case 2:
            for r in 0..<10 {
                for c in 0..<10 {
                    ctx.setAlpha(0.15 + CGFloat((r + c) % 5) * 0.14)
                    let d = s * 0.05
                    ctx.fillEllipse(in: CGRect(x: s * 0.08 + CGFloat(c) * s * 0.086, y: s * 0.08 + CGFloat(r) * s * 0.086, width: d, height: d))
                }
            }
        case 3:
            ctx.setAlpha(0.85)
            ctx.move(to: CGPoint(x: 0, y: s * 0.28))
            ctx.addLine(to: CGPoint(x: s * 0.34, y: s * 0.62))
            ctx.addLine(to: CGPoint(x: s * 0.6, y: s * 0.4))
            ctx.addLine(to: CGPoint(x: s, y: s * 0.78))
            ctx.addLine(to: CGPoint(x: s, y: 0)); ctx.addLine(to: CGPoint(x: 0, y: 0)); ctx.fillPath()
        case 4:
            ctx.setLineWidth(7)
            for band in 0..<5 {
                ctx.setAlpha(0.7 - CGFloat(band) * 0.1)
                let yBase = s * (0.35 + CGFloat(band) * 0.11)
                ctx.move(to: CGPoint(x: 0, y: yBase))
                for x in stride(from: 0.0, through: Double(s), by: 8) {
                    let y = yBase + sin(x / 70 + Double(band)) * Double(s) * 0.05
                    ctx.addLine(to: CGPoint(x: CGFloat(x), y: CGFloat(y)))
                }
                ctx.strokePath()
            }
        case 5:
            ctx.setAlpha(0.9)
            ctx.fillEllipse(in: CGRect(x: s * 0.42, y: s * 0.46, width: s * 0.62, height: s * 0.62))
            ctx.setBlendMode(.softLight)
            ctx.fillEllipse(in: CGRect(x: s * 0.1, y: s * 0.08, width: s * 0.3, height: s * 0.3))
        case 6:
            for i in 0..<6 {
                ctx.setAlpha(0.5 - CGFloat(i) * 0.06)
                ctx.setLineWidth(5)
                let inset = s * 0.1 + CGFloat(i) * s * 0.06
                ctx.stroke(CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2))
            }
        case 7:
            ctx.setLineWidth(4)
            let center = CGPoint(x: s * 0.5, y: s * 0.42)
            for i in 0..<24 {
                ctx.setAlpha(0.5)
                let a = Double(i) / 24 * 2 * .pi
                ctx.move(to: center)
                ctx.addLine(to: CGPoint(x: center.x + CGFloat(cos(a)) * s, y: center.y + CGFloat(sin(a)) * s))
                ctx.strokePath()
            }
        case 8:
            ctx.setAlpha(0.85)
            for i in 0..<5 {
                let inset = s * 0.14 + CGFloat(i) * s * 0.07
                ctx.setAlpha(0.7 - CGFloat(i) * 0.12)
                let path = CGPath(roundedRect: CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2),
                                  cornerWidth: s * 0.08, cornerHeight: s * 0.08, transform: nil)
                ctx.addPath(path); ctx.setLineWidth(6); ctx.strokePath()
            }
        default:
            for r in 0..<14 {
                for c in 0..<14 {
                    let d = s * 0.02 * CGFloat(r) / 6
                    ctx.setAlpha(0.5)
                    ctx.fillEllipse(in: CGRect(x: s * 0.05 + CGFloat(c) * s * 0.066, y: s * 0.05 + CGFloat(r) * s * 0.066, width: d, height: d))
                }
            }
        }
        ctx.restoreGState()
    }

    private static func drawVignette(in ctx: CGContext, size s: CGFloat) {
        let grad = CGGradient(colorsSpace: nil, colors: [
            CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0),
            CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45),
        ] as CFArray, locations: [0.55, 1])!
        ctx.drawRadialGradient(grad, startCenter: CGPoint(x: s / 2, y: s / 2), startRadius: 0,
                               endCenter: CGPoint(x: s / 2, y: s / 2), endRadius: s * 0.75, options: [])
    }

}
#endif
