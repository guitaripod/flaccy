import MidgarCore
#if DEBUG && (targetEnvironment(simulator) || os(macOS))
import FlaccyCore
import Foundation

/// The wantlist of the demo library: invented records with art of their own and a reason each, so that the page is full on every
/// client. Reachable only with `--seed-screenshots`.
enum WantlistDemo {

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

    /// The artists on the list themselves, who need a portrait.
    static var artists: [String] {
        wantedSpecs.filter { $0.kind == .artist }.map(\.artist)
    }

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

    static func seed(db: DatabaseManager) {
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
}
#endif
