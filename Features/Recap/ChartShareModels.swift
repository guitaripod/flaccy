import FlaccyCore
import Foundation

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// What a shared chart card shows: one of the Recap's top lists, the top albums as a cover grid, or the period at a
/// glance.
nonisolated enum ChartShareKind: String, CaseIterable, Sendable {
    case artists
    case albums
    case tracks
    case collage
    case overview

    var displayName: String {
        switch self {
        case .artists: String(localized: "Artists")
        case .albums: String(localized: "Albums")
        case .tracks: String(localized: "Tracks")
        case .collage: String(localized: "Collage")
        case .overview: String(localized: "Overview")
        }
    }

    var symbol: String {
        switch self {
        case .artists: "music.mic"
        case .albums: "square.stack"
        case .tracks: "music.note"
        case .collage: "square.grid.3x3.fill"
        case .overview: "chart.bar.fill"
        }
    }

    /// The list a flaccy.link page for this card carries: the overview leads with its artists, the collage with its
    /// albums.
    var linkKind: ChartShareLink.Kind {
        switch self {
        case .artists, .overview: .artists
        case .albums, .collage: .albums
        case .tracks: .tracks
        }
    }

    func hasContent(in data: RecapData) -> Bool {
        switch self {
        case .artists: !data.topArtists.isEmpty
        case .albums, .collage: !data.topAlbums.isEmpty
        case .tracks: !data.topTracks.isEmpty
        case .overview: data.hasContent
        }
    }
}

nonisolated extension ChartPeriod {

    /// How a shared card names the period, as a title.
    var shareTitle: String {
        switch self {
        case .week: String(localized: "Last 7 Days")
        case .month: String(localized: "Last 30 Days")
        case .threeMonths: String(localized: "Last 3 Months")
        case .sixMonths: String(localized: "Last 6 Months")
        case .year: String(localized: "Last 12 Months")
        case .allTime: String(localized: "All Time")
        }
    }

    /// The days a card covers, as its footer prints them: "Nov 19 – Dec 19, 2026",
    /// or "As of Dec 19, 2026" for all time.
    func shareSpan(endingAt end: Date = .now, calendar: Calendar = .current) -> String {
        let start: Date? = switch self {
        case .week: calendar.date(byAdding: .day, value: -6, to: end)
        case .month: calendar.date(byAdding: .day, value: -29, to: end)
        case .threeMonths: calendar.date(byAdding: .month, value: -3, to: end)
        case .sixMonths: calendar.date(byAdding: .month, value: -6, to: end)
        case .year: calendar.date(byAdding: .month, value: -12, to: end)
        case .allTime: nil
        }
        guard let start else {
            return String(localized: "As of \(end.formatted(date: .abbreviated, time: .omitted))")
        }
        let formatter = DateIntervalFormatter()
        formatter.calendar = calendar
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: start, to: end)
    }

    var linkSpan: ChartShareLink.Span {
        switch self {
        case .week: .week
        case .month: .month
        case .threeMonths: .threeMonths
        case .sixMonths: .sixMonths
        case .year: .year
        case .allTime: .allTime
        }
    }
}

/// One card the composer can draw: everything that changes its pixels.
nonisolated struct ChartShareRequest: Hashable, Sendable {
    let period: ChartPeriod
    let kind: ChartShareKind
    let format: StoryFormat
    let themeIndex: Int
}

/// Builds what travels with a card: the flaccy.link page for the chart and a plain-text list for places that take
/// words, not pictures.
nonisolated enum ChartShareText {

    static func link(kind: ChartShareKind, data: RecapData) -> URL? {
        ChartShareLink.url(for: ChartShareLink.Chart(kind: kind.linkKind, span: data.period.linkSpan, entries: entries(kind: kind, data: data)))
    }

    static func entries(kind: ChartShareKind, data: RecapData) -> [ChartShareLink.Entry] {
        switch kind.linkKind {
        case .artists:
            data.topArtists.map { ChartShareLink.Entry(title: $0.name, plays: $0.playCount) }
        case .albums:
            data.topAlbums.map { ChartShareLink.Entry(title: $0.name, artist: $0.artistName, plays: $0.playCount) }
        case .tracks:
            data.topTracks.map { ChartShareLink.Entry(title: $0.name, artist: $0.artistName, plays: $0.playCount) }
        }
    }

    /// "My top artists · Last 30 Days" followed by the first five, numbered, the way a message reads it.
    static func caption(kind: ChartShareKind, data: RecapData) -> String {
        let heading: String = switch kind.linkKind {
        case .artists: String(localized: "My top artists · \(data.period.shareTitle)").dotsKept
        case .albums: String(localized: "My top albums · \(data.period.shareTitle)").dotsKept
        case .tracks: String(localized: "My top tracks · \(data.period.shareTitle)").dotsKept
        }
        let lines = entries(kind: kind, data: data).prefix(5).enumerated().map { index, entry in
            entry.artist.isEmpty ? "\(index + 1). \(entry.title)" : "\(index + 1). \(entry.title) — \(entry.artist)"
        }
        return ([heading] + lines).joined(separator: "\n")
    }

    static func fileName(kind: ChartShareKind, period: ChartPeriod) -> String {
        "Flaccy \(kind.displayName) \(period.shareTitle).png"
    }
}
