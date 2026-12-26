#if targetEnvironment(simulator)
import FlaccyCore
import Foundation

/// What a paired phone would have sent, invented, for the screens that stay empty without one: two playlists and a week
/// of Discover. `--sample-phone` puts it in place for one launch and keeps none of it.
@MainActor
enum SamplePhone {

    static func installIfRequested(songs: [MediaItem]) {
        guard ProcessInfo.processInfo.arguments.contains("--sample-phone") else { return }
        WatchCatalogStore.shared.adopt(catalog(of: songs))
        WatchDiscoverStore.shared.pose(wrist)
    }

    private static func catalog(of songs: [MediaItem]) -> WatchCatalog {
        func stems(_ every: Int) -> [String] {
            songs.enumerated().filter { $0.offset.isMultiple(of: every) }.map { SyncStem.of($0.element.relativePath) }
        }
        return WatchCatalog(playlists: [
            WatchCatalog.Playlist(id: "p1", name: "Night Drive Home", isSmart: false, stems: stems(3)),
            WatchCatalog.Playlist(id: "s1", name: "Recently Added", isSmart: true, stems: stems(4)),
        ])
    }

    private static var wrist: Discover.Wrist {
        let today = Discover.Day(at: .now, secondsFromGMT: TimeZone.current.secondsFromGMT()).number
        let names = [
            ("Tidal Memory", "Oriel Banks"), ("The Long Way Down to the River", "Saffron Quarry"), ("Halogen", "Northern Arcade"),
            ("Small Hours", "Velvet Meridian"),
        ]
        let albums = names.enumerated().map { place, name in
            Discover.Leaf(
                day: place == 0 ? today : 0, id: "sample-\(place)", title: name.0, credit: name.1, date: "2026-11-20",
                genre: "Electronic", score: 88 - place, reviews: 12 + place, because: place == 0 ? SampleContent.heroArtist : ""
            )
        }
        return Discover.Wrist(week: [albums[0]], trending: Array(albums.dropFirst()), places: [])
    }
}
#endif
