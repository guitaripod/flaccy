import FlaccyCore
import Foundation
import UIKit
@testable import flaccy

/// Discover in small for tests: eight artists all heard with one another, three albums of each that the critics liked, and
/// everything a store needs to read them from a server on this device.
nonisolated enum DiscoverFixture {

    static let artists = ["Rook", "Heron", "Wren", "Finch", "Oak", "Elm", "Ash", "Yew"]
    static let titles = ["First", "Second", "Third"]

    static let catalog: String = {
        var lines = ["flaccy-discover\t1\t2026-12-20", "g\trock\tRock"]
        for place in artists.indices {
            let near = artists.indices.filter { $0 != place }.enumerated().map { "\($0.element):\(99 - 4 * $0.offset)" }
            lines.append("a\tartist-\(place)\t\(artists[place])\t\(near.joined(separator: " "))\t")
        }
        for place in artists.indices {
            for number in titles.indices {
                let score = 78 + place + 4 * number
                lines.append([
                    "r", id(place, number), title(place, number), "", "\(place)", "\(1971 + 10 * number + place)-06-15", "a", "0", "\(score)", "8", "\(90 - 6 * number - place)",
                    "10", "\(1_000 + 10 * place + number)", art(place, number), "336699", "",
                ].joined(separator: "\t"))
            }
        }
        return (lines + ["l\ttrending\t0:0 4:0 8:0"]).joined(separator: "\n") + "\n"
    }()

    /// The day's own feed: one album more than the catalogue has.
    static let feed = """
        flaccy-discover\t1\t2026-12-24
        g\trock\tRock
        a\tartist-0\tRook\t\t
        r\tQ99\tFourth Rook\t\t0\t2026-12-18\ta\t0\t91\t12\t95\t9\t1999\tMusic1/abcdef99-0000/99.png\t112233\t
        l\ttrending\t0:0

        """

    static let charts = """
        flaccy-discover\t1\t2026-12-24
        g\trock\tRock
        a\tartist-4\tOak\t\t
        r\tQ51\tFirst Oak\t\t0\t1975-06-15\ta\t0\t82\t8\t86\t10\t1040\t\(art(4, 0))\t336699\t
        l\tbestsellers\t0:0

        """

    static func id(_ artist: Int, _ number: Int) -> String { "Q\(artist + 1)\(number + 1)" }

    static func title(_ artist: Int, _ number: Int) -> String { "\(titles[number]) \(artists[artist])" }

    static func art(_ artist: Int, _ number: Int) -> String { "Music1/abcdef\(artist)\(number)-0000/\(artist)\(number).png" }

    /// The library's copy of an album of the catalogue, whole.
    static func shelved(_ artist: Int, _ number: Int) -> Album {
        shelved(title(artist, number), by: artists[artist])
    }

    static func shelved(_ title: String, by artist: String) -> Album {
        let songs = (1...10).map { number in
            Track(
                fileURL: URL(fileURLWithPath: "/lib/\(artist)/\(title)/\(number).flac"), title: "Song \(number)", artist: artist, albumTitle: title,
                albumArtist: nil, trackNumber: number, duration: 200, artwork: nil, dbID: nil, codec: "FLAC", bitDepth: 16, sampleRate: 44_100, channels: 2
            )
        }
        return Album(title: title, artist: artist, artwork: nil, tracks: songs, year: nil, genre: nil)
    }

    /// What the server says to a path of Discover's, each file under a tag of its own; the charts are of the United States
    /// alone.
    static func answer(_ path: String) -> LoopbackServer.Answer? {
        switch path {
        case "/v1/discover/catalog": text(catalog, tag: "\"catalog-1\"")
        case "/v1/discover/feed": text(feed, tag: "\"feed-1\"")
        case "/v1/discover/charts/us": text(charts, tag: "\"us-1\"")
        default: path.hasPrefix("/image/thumb/") ? LoopbackServer.Answer(type: "image/png", body: "", picture: picture) : nil
        }
    }

    private static func text(_ body: String, tag: String) -> LoopbackServer.Answer {
        LoopbackServer.Answer(type: "text/plain", body: body, tag: tag)
    }

    static let picture: Data = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40), format: format).pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
    }()

    static func folder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "Discover-\(UUID().uuidString)", directoryHint: .isDirectory)
    }
}
