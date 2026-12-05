import UIKit
import XCTest
@testable import flaccy

/// Every Year in Music card renders at its export size for every theme, with cover art and without it. Set
/// `FLACCY_RENDER_DIR` (through `TEST_RUNNER_FLACCY_RENDER_DIR` on a simulator) to also write each card as a PNG for
/// a visual pass.
nonisolated final class YearInMusicCardTests: XCTestCase {

    @MainActor func testEveryCardRendersAtItsExportSizeInEveryTheme() throws {
        let data = Self.sampleData()
        let artworks = [("art", Self.sampleArtwork(for: data)), ("bare", StoryArtwork.empty)]
        for (artName, artwork) in artworks {
            for theme in StoryTheme.all(for: data, artwork: artwork) {
                for slide in StorySlide.allCases {
                    let image = try XCTUnwrap(StoryCardRenderer.makeImage(slide: slide, data: data, artwork: artwork, theme: theme))
                    XCTAssertEqual(image.size.width * image.scale, 1080)
                    XCTAssertEqual(image.size.height * image.scale, 1920)
                    write(image, name: "\(artName)-\(theme.name)-\(slide.rawValue)-\(slide.displayName)")
                }
                let poster = try XCTUnwrap(StoryCardRenderer.makeImage(slide: .poster, data: data, artwork: artwork, theme: theme, format: .post))
                XCTAssertEqual(poster.size.height * poster.scale, 1350)
                write(poster, name: "\(artName)-\(theme.name)-post")
            }
        }
    }

    @MainActor func testASparseYearStillFillsEveryCard() throws {
        let data = Self.sampleData(sparse: true)
        let theme = StoryTheme.all(for: data, artwork: .empty)[0]
        for slide in StorySlide.allCases {
            let image = try XCTUnwrap(StoryCardRenderer.makeImage(slide: slide, data: data, artwork: .empty, theme: theme))
            XCTAssertEqual(image.size.height * image.scale, 1920)
            write(image, name: "sparse-\(slide.rawValue)-\(slide.displayName)")
        }
    }

    @MainActor func testTheFirstThemeWearsTheTopCoversColour() throws {
        let data = Self.sampleData()
        let artwork = Self.sampleArtwork(for: data)
        let cover = try XCTUnwrap(artwork.backdrop)
        let palette = try XCTUnwrap(ArtworkPaletteExtractor.extract(from: cover))
        let coverHue = Self.hue(of: palette.colors.max { Self.saturation(of: $0) < Self.saturation(of: $1) } ?? .black)
        let themeHue = Self.hue(of: StoryTheme.all(for: data, artwork: artwork)[0].accent)
        let distance = min(abs(coverHue - themeHue), 1 - abs(coverHue - themeHue))
        XCTAssertLessThan(distance, 0.05, "cover hue \(coverHue), theme hue \(themeHue)")
        XCTAssertEqual(StoryTheme.all(for: data, artwork: .empty).count, 5)
    }

    private static func hue(of color: UIColor) -> CGFloat {
        var hue: CGFloat = 0
        color.getHue(&hue, saturation: nil, brightness: nil, alpha: nil)
        return hue
    }

    private static func saturation(of color: UIColor) -> CGFloat {
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        color.getHue(nil, saturation: &saturation, brightness: &brightness, alpha: nil)
        return saturation * min(1, brightness * 1.6)
    }

    private func write(_ image: UIImage, name: String) {
        guard let directory = ProcessInfo.processInfo.environment["FLACCY_RENDER_DIR"], let png = image.pngData() else { return }
        let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        try? png.write(to: url)
    }

    private static func sampleData(sparse: Bool = false) -> YearInMusicData {
        let artists = sparse
            ? [ChartArtist(rank: 1, name: "Nils Frahm", playCount: 14)]
            : [
                ChartArtist(rank: 1, name: "Phoebe Bridgers", playCount: 612),
                ChartArtist(rank: 2, name: "Godspeed You! Black Emperor", playCount: 344),
                ChartArtist(rank: 3, name: "坂本龍一", playCount: 298),
                ChartArtist(rank: 4, name: "Bon Iver", playCount: 251),
                ChartArtist(rank: 5, name: "Röyksopp", playCount: 187),
            ]
        let tracks = sparse
            ? [
                ChartTrack(rank: 1, name: "Says", artistName: "Nils Frahm", playCount: 9),
                ChartTrack(rank: 2, name: "Ambre", artistName: "Nils Frahm", playCount: 5),
            ]
            : [
                ChartTrack(rank: 1, name: "Motion Sickness", artistName: "Phoebe Bridgers", playCount: 141),
                ChartTrack(rank: 2, name: "Storm (Lift Yr. Skinny Fists Like Antennas to Heaven)", artistName: "Godspeed You! Black Emperor", playCount: 96),
                ChartTrack(rank: 3, name: "Merry Christmas Mr. Lawrence", artistName: "坂本龍一", playCount: 88),
                ChartTrack(rank: 4, name: "Holocene", artistName: "Bon Iver", playCount: 80),
                ChartTrack(rank: 5, name: "Eple", artistName: "Röyksopp", playCount: 64),
            ]
        let albums = sparse
            ? [ChartAlbum(rank: 1, name: "Spaces", artistName: "Nils Frahm", playCount: 14, imageURL: nil)]
            : [
                ChartAlbum(rank: 1, name: "Punisher", artistName: "Phoebe Bridgers", playCount: 402, imageURL: nil),
                ChartAlbum(rank: 2, name: "Lift Your Skinny Fists", artistName: "Godspeed You! Black Emperor", playCount: 244, imageURL: nil),
                ChartAlbum(rank: 3, name: "async", artistName: "坂本龍一", playCount: 190, imageURL: nil),
                ChartAlbum(rank: 4, name: "Bon Iver", artistName: "Bon Iver", playCount: 171, imageURL: nil),
            ]
        var peak = DateComponents()
        peak.year = 2025
        peak.month = 11
        peak.day = 14
        return YearInMusicData(
            year: 2025,
            totalPlays: sparse ? 14 : 9_812,
            totalMinutes: sparse ? 52 : 41_233,
            distinctArtists: sparse ? 1 : 418,
            distinctAlbums: sparse ? 1 : 692,
            distinctTracks: sparse ? 2 : 3_105,
            topArtists: artists,
            topAlbums: albums,
            topTracks: tracks,
            peakDay: sparse ? nil : Calendar.current.date(from: peak),
            peakDayPlays: sparse ? 0 : 121,
            peakHour: sparse ? nil : 23,
            longestStreak: sparse ? 1 : 47,
            persona: sparse ? "Explorer" : "Night Owl",
            artistTopAlbums: [:],
            trackAlbums: [:],
            monthlyPlays: sparse ? [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 14, 0] : [512, 604, 688, 731, 802, 655, 590, 701, 845, 990, 1_421, 1_073]
        )
    }

    private static func sampleArtwork(for data: YearInMusicData) -> StoryArtwork {
        let hues: [CGFloat] = [0.58, 0.04, 0.92, 0.33, 0.12, 0.72]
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
        return StoryArtwork(
            collage: (0..<4).map { cover($0) },
            artistRows: data.topArtists.indices.map { cover($0 + 1) },
            trackRows: data.topTracks.indices.map { $0 == 2 ? nil : cover($0 + 2) }
        )
    }
}
