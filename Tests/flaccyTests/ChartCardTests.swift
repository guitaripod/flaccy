import FlaccyCore
import UIKit
import XCTest
@testable import flaccy

/// Every chart share card renders at its export size in both shapes, with covers and without, full and sparse, and a
/// whole card set draws well inside a frame budget per card. Set `FLACCY_RENDER_DIR` (through
/// `TEST_RUNNER_FLACCY_RENDER_DIR` on a simulator) to also write each card as a PNG for a visual pass.
nonisolated final class ChartCardTests: XCTestCase {

    @MainActor func testEveryKindRendersAtItsExportSizeInBothShapes() throws {
        for (name, data, artwork) in [
            ("full", Self.sampleData(), Self.sampleArtwork()),
            ("bare", Self.sampleData(), ChartShareArtwork.empty),
            ("sparse", Self.sampleData(sparse: true), ChartShareArtwork.empty),
        ] {
            let theme = StoryTheme.all(seed: "chart", backdrop: artwork.backdrop)[0]
            for kind in ChartShareKind.allCases {
                for format in [StoryFormat.story, .post] {
                    let image = try XCTUnwrap(ChartCardRenderer.makeImage(kind: kind, data: data, artwork: artwork, theme: theme, format: format))
                    XCTAssertEqual(image.size.width * image.scale, 1080)
                    XCTAssertEqual(image.size.height * image.scale, format == .story ? 1920 : 1350)
                    write(image, name: "chart-\(name)-\(kind.rawValue)-\(format == .story ? "story" : "post")")
                }
            }
        }
    }

    @MainActor func testAWholeCardSetDrawsWellInsideItsBudget() throws {
        let data = Self.sampleData()
        let artwork = Self.sampleArtwork()
        let theme = StoryTheme.all(seed: "chart", backdrop: artwork.backdrop)[0]
        _ = ChartCardRenderer.makeImage(kind: .artists, data: data, artwork: artwork, theme: theme)
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for kind in ChartShareKind.allCases {
                _ = ChartCardRenderer.makeImage(kind: kind, data: data, artwork: artwork, theme: theme)
            }
        }
        let perCard = elapsed / ChartShareKind.allCases.count
        print("CHART CARD RENDER \(perCard.formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 1)))) per card")
        XCTAssertLessThan(perCard, .milliseconds(150))
    }

    func testTheLinkCarriesTheListTheCardShows() throws {
        let data = Self.sampleData()
        let albums = try XCTUnwrap(ChartShareText.link(kind: .collage, data: data))
        let code = try XCTUnwrap(albums.pathComponents.last)
        let chart = try XCTUnwrap(ChartShareLink.chart(fromCode: code))
        XCTAssertEqual(chart.kind, .albums)
        XCTAssertEqual(chart.span, .month)
        XCTAssertEqual(chart.entries.first, ChartShareLink.Entry(title: "Punisher", artist: "Phoebe Bridgers", plays: 102))
        XCTAssertEqual(ChartShareText.caption(kind: .artists, data: data).components(separatedBy: "\n").count, 6)
        XCTAssertNil(ChartShareText.link(kind: .tracks, data: Self.sampleData(sparse: true, withTracks: false)))
    }

    private func write(_ image: UIImage, name: String) {
        guard let directory = ProcessInfo.processInfo.environment["FLACCY_RENDER_DIR"], let png = image.pngData() else { return }
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
    }

    private static func sampleData(sparse: Bool = false, withTracks: Bool = true) -> RecapData {
        let artistNames = ["Phoebe Bridgers", "Godspeed You! Black Emperor", "坂本龍一", "Bon Iver", "Röyksopp", "Nils Frahm", "Sigur Rós", "Burial", "Björk", "Aphex Twin"]
        let albumNames = [
            ("Punisher", "Phoebe Bridgers"), ("Lift Your Skinny Fists Like Antennas to Heaven", "Godspeed You! Black Emperor"),
            ("async", "坂本龍一"), ("Bon Iver", "Bon Iver"), ("Melody A.M.", "Röyksopp"), ("Spaces", "Nils Frahm"),
            ("Ágætis byrjun", "Sigur Rós"), ("Untrue", "Burial"), ("Homogenic", "Björk"),
        ]
        let trackNames = [
            ("Motion Sickness", "Phoebe Bridgers"), ("Storm", "Godspeed You! Black Emperor"), ("Merry Christmas Mr. Lawrence", "坂本龍一"),
            ("Holocene", "Bon Iver"), ("Eple", "Röyksopp"), ("Says", "Nils Frahm"), ("Svefn-g-englar", "Sigur Rós"),
            ("Archangel", "Burial"), ("Jóga", "Björk"), ("Avril 14th", "Aphex Twin"),
        ]
        let count = sparse ? 1 : 10
        return RecapData(
            userInfo: nil,
            period: .month,
            totalPlays: sparse ? 9 : 1_640,
            totalMinutes: sparse ? 31 : 6_210,
            topArtists: artistNames.prefix(count).enumerated().map { ChartArtist(rank: $0.offset + 1, name: $0.element, playCount: 240 - $0.offset * 21) },
            topAlbums: albumNames.prefix(sparse ? 1 : 9).enumerated().map {
                ChartAlbum(rank: $0.offset + 1, name: $0.element.0, artistName: $0.element.1, playCount: 102 - $0.offset * 9, imageURL: nil)
            },
            topTracks: withTracks
                ? trackNames.prefix(count).enumerated().map { ChartTrack(rank: $0.offset + 1, name: $0.element.0, artistName: $0.element.1, playCount: 41 - $0.offset * 3) }
                : [],
            listeningClock: Array(repeating: 1, count: 24),
            streak: sparse ? 1 : 12,
            heatmap: [:],
            persona: sparse ? "Newcomer" : "Night Owl"
        )
    }

    private static func sampleArtwork() -> ChartShareArtwork {
        let hues: [CGFloat] = [0.58, 0.04, 0.92, 0.33, 0.12, 0.72, 0.48, 0.2, 0.84, 0.66]
        func cover(_ index: Int) -> UIImage {
            let hue = hues[index % hues.count]
            return UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300)).image { context in
                let colors = [UIColor(hue: hue, saturation: 0.7, brightness: 0.85, alpha: 1), UIColor(hue: hue + 0.08, saturation: 0.9, brightness: 0.3, alpha: 1)]
                let gradient = CGGradient(colorsSpace: nil, colors: colors.map(\.cgColor) as CFArray, locations: [0, 1])!
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 300, y: 300), options: [])
                UIColor.white.withAlphaComponent(0.25).setFill()
                context.cgContext.fillEllipse(in: CGRect(x: 60 + CGFloat(index * 17 % 80), y: 70, width: 150, height: 150))
            }
        }
        return ChartShareArtwork(
            artists: (0..<10).map { $0 == 3 ? nil : cover($0 + 1) },
            albums: (0..<9).map { $0 == 4 ? nil : cover($0) },
            tracks: (0..<10).map { cover($0 + 2) }
        )
    }
}
