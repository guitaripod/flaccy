import Foundation

/// The line under a recap reminder's title, written once for iPhone, iPad and the Mac.
nonisolated enum RecapTeaser {

    /// With fewer plays than this in the period nobody has been on repeat.
    static let leastPlays = 3

    /// The artist heard most in the period with that artist's own plays, counted as the Recap page counts them.
    static func body(for period: ChartPeriod, fallback: String) async -> String {
        let leader = await Task.detached(priority: .utility) {
            LastFMStatsService.shared.topArtists(period: period, limit: 1).first
        }.value
        return body(leader: leader, fallback: fallback)
    }

    /// The title of the notice on the first of December. The year goes in as words: as a number it takes the thousands
    /// separator, and the notice said "Your 2,026 Year in Music is here".
    static func yearlyTitle(_ year: Int) -> String {
        String(localized: "Your \(year.asYear()) Year in Music is here ✨")
    }

    static func body(leader: ChartArtist?, fallback: String) -> String {
        guard let leader, leader.playCount >= leastPlays else { return fallback }
        return String(localized: "\(leader.name) has been on repeat — \(leader.playCount) plays and counting. See your recap.")
    }
}
