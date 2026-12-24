import FlaccyCore
import Foundation

/// The words of the once-per-library Debut: the second act's two headlines, the
/// summary card that closes it, and the two lines Settings keeps forever after.
/// Act I borrows `LibraryLoadPhaseCopy`, because the phases it narrates are the
/// same phases every rescan narrates.
nonisolated enum LibraryDebutCopy {

    /// Act II names the source it is waiting on rather than the phase it is in,
    /// because by then the library is already browsable and the reader is being
    /// told what is still improving, not what is still blocking.
    static func headline(for scope: EnrichmentScope) -> String {
        switch scope {
        case .aiBatch: return String(localized: "Cleaning up your tags")
        case .album, .artist: return String(localized: "Finding your covers")
        }
    }

    static func explanation(for scope: EnrichmentScope) -> String {
        switch scope {
        case .aiBatch:
            return String(localized: "Flaccy's AI turns scrambled filenames into real titles, artists and albums.")
        case .album, .artist:
            return String(localized: "Looking up artwork, years and genres for every album.")
        }
    }

    static var trialChip: String {
        String(localized: "AI · included in the free trial").dotsKept
    }

    static var aiSkippedHeadline: String {
        String(localized: "Tag cleanup skipped — your trial has ended")
    }

    static var aiSkippedAction: String {
        String(localized: "Turn on AI cleanup")
    }

    static var cardTitle: String {
        String(localized: "Your library is ready.")
    }

    enum Stat {
        case tracks, albums, artists, duration
    }

    static func statLabel(_ stat: Stat) -> String {
        switch stat {
        case .tracks: return String(localized: "Tracks")
        case .albums: return String(localized: "Albums")
        case .artists: return String(localized: "Artists")
        case .duration: return String(localized: "Of music")
        }
    }

    /// How long the library plays for, in the two largest units that say something and each cut off rather than rounded:
    /// days and hours for a big one, minutes for one album, seconds for one short song.
    static func duration(_ seconds: Double) -> String {
        let length = seconds.isFinite ? max(0, seconds) : 0
        let units: Set<Duration.UnitsFormatStyle.Unit> = switch length {
        case 86_400...: [.days, .hours]
        case 3_600...: [.hours, .minutes]
        case 60...: [.minutes]
        default: [.seconds]
        }
        return Duration.seconds(length).formatted(
            .units(allowed: units, width: .wide, maximumUnitCount: 2, fractionalPart: .hide(rounded: .down))
        )
    }

    static func coversLine(coversResolved: Int, albumsDated: Int) -> String {
        String(localized: "\(coversResolved) covers found · \(albumsDated) albums dated").dotsKept
    }

    static func aiLine(cleanedTracks: Int) -> String {
        String(localized: "\(cleanedTracks) tracks cleaned up by Flaccy AI")
    }

    static func qualityLine(losslessPercent: Int, averageBitrate: Int) -> String {
        let share = losslessPercent.formatted(.percent)
        let bitrate = LibraryLoadPhaseCopy.number(averageBitrate)
        return String(localized: "\(share) lossless · \(bitrate) kbps average").dotsKept
    }

    static var paywallLine: String {
        String(localized: "Tag cleanup is powered by Flaccy AI — included in Flaccy Lifetime.")
    }

    static var primaryAction: String {
        String(localized: "Take me to my music")
    }

    static var secondaryAction: String {
        String(localized: "See what's included")
    }

    /// What Settings keeps of the first run. A library whose tags needed no help, or got none, is not told so in a zero.
    static func settingsSummary(builtOn: Date, trackCount: Int, aiCleanedTracks: Int) -> String {
        let day = LibraryLoadPhaseCopy.day(builtOn)
        guard aiCleanedTracks > 0 else {
            return String(localized: "Library built \(day) · \(trackCount) tracks").dotsKept
        }
        return String(localized: "Library built \(day) · \(trackCount) tracks · \(aiCleanedTracks) cleaned up by AI").dotsKept
    }

    /// The Debut is gated on one row in this library's database, so a reinstall
    /// or a reset earns it again. The footer says so rather than letting the
    /// summary look like a claim about the person.
    static var settingsCaveat: String {
        String(localized: "The setup summary belongs to this library. Reinstalling or resetting builds a new one.")
    }

    static var watchCardTitle: String {
        String(localized: "Ready.")
    }

    static func watchCardDetail(trackCount: Int, albumCount: Int) -> String {
        let tracks = String(localized: "\(trackCount) tracks")
        let albums = String(localized: "\(albumCount) albums")
        return String(localized: "\(tracks) · \(albums) on your wrist").dotsKept
    }
}
