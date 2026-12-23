import Foundation

/// One stored play of a song: when, and for how long.
public struct SongPlay: Sendable, Equatable {
    public var timestamp: Int64
    /// Seconds played, 0 for a play pulled from Last.fm without a length.
    public var duration: Int64

    public init(timestamp: Int64, duration: Int64) {
        self.timestamp = timestamp
        self.duration = duration
    }
}

/// How Behind the Song speaks of the person and the song playing.
public enum SongListeningStanding: Sendable, Equatable {
    case firstListen
    case mostPlayed(plays: Int)
    case ranked(rank: Int, plays: Int)
    case artistFavorite(plays: Int)
    case played(plays: Int)
}

/// One song's listening history as Behind the Song under the player tells it: how often, since when, in which years,
/// and where it ranks among the artist's songs and every song played. Mirrors `linux/shared/src/song_listening.rs`.
public struct SongListening: Sendable, Equatable {
    /// The deepest rank the card names; past it the card counts plays only.
    public static let namedRankLimit = 100

    public var plays: Int
    public var firstTimestamp: Int64?
    public var lastTimestamp: Int64?
    public var measuredSeconds: Int64
    /// Plays stored without a length, which count as the song's own length.
    public var unmeasuredPlays: Int
    /// Plays per local calendar year, oldest first, from the year of the first dated play through the year asked for,
    /// quiet years included as zero.
    public var years: [ArtistYearPlays]
    /// 1 for the artist's song played most; nil without plays.
    public var rankInArtist: Int?
    /// How many of the artist's songs have been played at all.
    public var artistSongsPlayed: Int
    /// 1 for the most played song in the whole history; nil without plays.
    public var rank: Int?

    public init(
        plays: Int = 0,
        firstTimestamp: Int64? = nil,
        lastTimestamp: Int64? = nil,
        measuredSeconds: Int64 = 0,
        unmeasuredPlays: Int = 0,
        years: [ArtistYearPlays] = [],
        rankInArtist: Int? = nil,
        artistSongsPlayed: Int = 0,
        rank: Int? = nil
    ) {
        self.plays = plays
        self.firstTimestamp = firstTimestamp
        self.lastTimestamp = lastTimestamp
        self.measuredSeconds = measuredSeconds
        self.unmeasuredPlays = unmeasuredPlays
        self.years = years
        self.rankInArtist = rankInArtist
        self.artistSongsPlayed = artistSongsPlayed
        self.rank = rank
    }

    /// Folds a song's plays into its history, the timeline running through `throughYear`. Plays before 2002 count
    /// towards the total but carry no date.
    public static func tally(_ plays: [SongPlay], throughYear: Int, calendar: Calendar = .listening) -> SongListening {
        var listening = SongListening(plays: plays.count)
        var years: [Int: Int] = [:]
        for play in plays {
            if play.duration > 0 {
                listening.measuredSeconds += play.duration
            } else {
                listening.unmeasuredPlays += 1
            }
            guard play.timestamp >= ArtistListening.earliestDated else { continue }
            years[ArtistListening.localYear(play.timestamp, calendar: calendar), default: 0] += 1
            listening.firstTimestamp = min(listening.firstTimestamp ?? play.timestamp, play.timestamp)
            listening.lastTimestamp = max(listening.lastTimestamp ?? play.timestamp, play.timestamp)
        }
        if let start = years.keys.min() {
            let end = max(throughYear, years.keys.max() ?? start)
            listening.years = (start...end).map { ArtistYearPlays(year: $0, plays: years[$0] ?? 0) }
        }
        return listening
    }

    /// Time spent with the song: every measured play as measured, every other play as `length` seconds, or
    /// `ArtistListening.fallbackPlaySeconds` when the length is unknown.
    public func seconds(length: Int64) -> Int64 {
        let each = length > 0 ? length : ArtistListening.fallbackPlaySeconds
        return measuredSeconds + Int64(unmeasuredPlays) * each
    }

    /// The year with the most plays, the latest of a tie.
    public var peakYear: ArtistYearPlays? {
        years.filter { $0.plays > 0 }.max { ($0.plays, $0.year) < ($1.plays, $1.year) }
    }

    /// The last `limit` years of the timeline, for a chart that has room for that many bars.
    public func timeline(limit: Int) -> [ArtistYearPlays] {
        Array(years.suffix(max(0, limit)))
    }

    /// The card's headline: the person's most played song, a place in their top hundred, their favourite by this
    /// artist, plays alone, or a first listen.
    public var standing: SongListeningStanding {
        guard plays > 0 else { return .firstListen }
        switch rank {
        case 1?: return .mostPlayed(plays: plays)
        case let rank? where rank <= Self.namedRankLimit: return .ranked(rank: rank, plays: plays)
        default: break
        }
        if rankInArtist == 1, artistSongsPlayed >= 2 { return .artistFavorite(plays: plays) }
        return .played(plays: plays)
    }

    /// Whole days from the first dated play to `now`, nil without one.
    public func daysSinceFirst(now: Date) -> Int? {
        guard let firstTimestamp else { return nil }
        return max(0, Int((now.timeIntervalSince1970 - TimeInterval(firstTimestamp)) / 86_400))
    }
}
