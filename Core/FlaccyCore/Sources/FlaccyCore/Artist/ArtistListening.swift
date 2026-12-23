import Foundation

/// One stored play of an artist.
public struct ArtistPlay: Sendable, Equatable {
    public var timestamp: Int64
    public var titleKey: String
    public var title: String
    /// Seconds played, 0 for a play pulled from Last.fm without a length.
    public var duration: Int64

    public init(timestamp: Int64, titleKey: String, title: String, duration: Int64) {
        self.timestamp = timestamp
        self.titleKey = titleKey
        self.title = title
        self.duration = duration
    }
}

/// One song's plays, under the spelling heard most.
public struct ArtistSongPlays: Sendable, Equatable {
    public var titleKey: String
    public var title: String
    public var plays: Int
    public var measuredSeconds: Int64
    /// Plays stored without a length, whose minutes the caller estimates from the library's copy of the song.
    public var unmeasuredPlays: Int

    public init(titleKey: String, title: String, plays: Int, measuredSeconds: Int64, unmeasuredPlays: Int) {
        self.titleKey = titleKey
        self.title = title
        self.plays = plays
        self.measuredSeconds = measuredSeconds
        self.unmeasuredPlays = unmeasuredPlays
    }
}

/// Plays in one local calendar year.
public struct ArtistYearPlays: Sendable, Equatable {
    public var year: Int
    public var plays: Int

    public init(year: Int, plays: Int) {
        self.year = year
        self.plays = plays
    }
}

/// The earliest dated play of an artist: when, and the song.
public struct ArtistFirstPlay: Sendable, Equatable {
    public var timestamp: Int64
    public var title: String

    public init(timestamp: Int64, title: String) {
        self.timestamp = timestamp
        self.title = title
    }
}

/// What the You and the Artist card states, worked out from the history and the songs the library owns.
public struct ArtistListeningFacts: Sendable, Equatable {
    public var plays: Int
    public var seconds: Int64
    public var rank: Int?
    public var heard: Int
    public var owned: Int

    public init(plays: Int, seconds: Int64, rank: Int?, heard: Int, owned: Int) {
        self.plays = plays
        self.seconds = seconds
        self.rank = rank
        self.heard = heard
        self.owned = owned
    }
}

/// How the hero speaks of the person and the artist: their favourite, a place in their top hundred, or plays alone.
public enum ArtistListeningStanding: Sendable, Equatable {
    case mostPlayed(plays: Int)
    case ranked(rank: Int, plays: Int)
    case played(plays: Int)
}

/// One artist's listening history as their page tells it: how often, since when, in which years, which songs, and
/// where the artist ranks among everyone the person listens to. Mirrors `linux/shared/src/artist/listening.rs`.
public struct ArtistListening: Sendable, Equatable {
    /// Plays before 2002-01-01 UTC carry no real date.
    public static let earliestDated: Int64 = 1_009_843_200
    /// Seconds a play stored without a length counts for when the library has no copy of the song to measure.
    public static let fallbackPlaySeconds: Int64 = 210
    /// The deepest rank the hero names; past it the hero counts plays only.
    public static let namedRankLimit = 100

    public var plays: Int
    public var first: ArtistFirstPlay?
    public var lastTimestamp: Int64?
    /// Plays per local calendar year, oldest first, from the year of the first dated play through the year asked
    /// for, quiet years included as zero so the timeline shows the gaps too.
    public var years: [ArtistYearPlays]
    /// Most played first, then by title.
    public var songs: [ArtistSongPlays]
    /// 1 for the person's most played artist; nil without plays.
    public var rank: Int?

    public init(
        plays: Int = 0,
        first: ArtistFirstPlay? = nil,
        lastTimestamp: Int64? = nil,
        years: [ArtistYearPlays] = [],
        songs: [ArtistSongPlays] = [],
        rank: Int? = nil
    ) {
        self.plays = plays
        self.first = first
        self.lastTimestamp = lastTimestamp
        self.years = years
        self.songs = songs
        self.rank = rank
    }

    /// The year with the most plays, the latest of a tie.
    public var peakYear: ArtistYearPlays? {
        years.filter { $0.plays > 0 }.max { ($0.plays, $0.year) < ($1.plays, $1.year) }
    }

    /// The hero's words about the person and the artist, nil before any play.
    public var standing: ArtistListeningStanding? {
        guard plays > 0 else { return nil }
        switch rank {
        case 1?: return .mostPlayed(plays: plays)
        case let rank? where rank <= Self.namedRankLimit: return .ranked(rank: rank, plays: plays)
        default: return .played(plays: plays)
        }
    }

    /// Folds an artist's plays into their history, the timeline running through `throughYear` (the current year,
    /// so a quiet spell since the last play shows as one).
    public static func tally(_ plays: [ArtistPlay], throughYear: Int, calendar: Calendar = .listening) -> ArtistListening {
        struct Song {
            var spellings: [String: (count: Int, latest: Int64)] = [:]
            var plays = 0
            var measuredSeconds: Int64 = 0
            var unmeasuredPlays = 0
        }
        var songs: [String: Song] = [:]
        var years: [Int: Int] = [:]
        var first: ArtistFirstPlay?
        var last: Int64?
        for play in plays {
            var song = songs[play.titleKey, default: Song()]
            song.plays += 1
            if play.duration > 0 {
                song.measuredSeconds += play.duration
            } else {
                song.unmeasuredPlays += 1
            }
            let spelling = song.spellings[play.title, default: (0, .min)]
            song.spellings[play.title] = (spelling.count + 1, max(spelling.latest, play.timestamp))
            songs[play.titleKey] = song
            guard play.timestamp >= earliestDated else { continue }
            years[localYear(play.timestamp, calendar: calendar), default: 0] += 1
            if first.map({ play.timestamp < $0.timestamp }) ?? true {
                first = ArtistFirstPlay(timestamp: play.timestamp, title: play.title)
            }
            last = max(last ?? play.timestamp, play.timestamp)
        }
        var timeline: [ArtistYearPlays] = []
        if let start = years.keys.min() {
            let end = max(throughYear, years.keys.max() ?? start)
            timeline = (start...end).map { ArtistYearPlays(year: $0, plays: years[$0] ?? 0) }
        }
        let songPlays = songs.map { key, song in
            ArtistSongPlays(
                titleKey: key,
                title: mostHeard(song.spellings),
                plays: song.plays,
                measuredSeconds: song.measuredSeconds,
                unmeasuredPlays: song.unmeasuredPlays
            )
        }.sorted { $0.plays != $1.plays ? $0.plays > $1.plays : $0.title.unicodeScalars.lexicographicallyPrecedes($1.title.unicodeScalars) }
        return ArtistListening(plays: plays.count, first: first, lastTimestamp: last, years: timeline, songs: songPlays)
    }

    /// The card's figures. `owned` is each owned song's title key with its length in seconds; time listened counts a
    /// play stored without a length as the library copy's length, or `fallbackPlaySeconds` without one.
    public func facts(owned: [(titleKey: String, seconds: Int64)]) -> ArtistListeningFacts {
        var lengths: [String: Int64] = [:]
        for song in owned { lengths[song.titleKey] = song.seconds }
        let seconds = songs.reduce(Int64(0)) { total, song in
            let length = lengths[song.titleKey].flatMap { $0 > 0 ? $0 : nil } ?? Self.fallbackPlaySeconds
            return total + song.measuredSeconds + Int64(song.unmeasuredPlays) * length
        }
        let played = Set(songs.map(\.titleKey))
        let heard = lengths.keys.filter(played.contains).count
        return ArtistListeningFacts(plays: plays, seconds: seconds, rank: rank, heard: heard, owned: lengths.count)
    }

    /// The positions in `ownedTitleKeys` of the songs the history has no play of, each title once, in the order given.
    public func unheard(ownedTitleKeys: [String]) -> [Int] {
        let played = Set(songs.map(\.titleKey))
        var seen = Set<String>()
        return ownedTitleKeys.indices.filter { index in
            let key = ownedTitleKeys[index]
            return !played.contains(key) && seen.insert(key).inserted
        }
    }

    /// The spelling heard most, ties to the one heard last, then the alphabetically first.
    private static func mostHeard(_ spellings: [String: (count: Int, latest: Int64)]) -> String {
        spellings.max { lhs, rhs in
            if lhs.value.count != rhs.value.count { return lhs.value.count < rhs.value.count }
            if lhs.value.latest != rhs.value.latest { return lhs.value.latest < rhs.value.latest }
            return rhs.key.unicodeScalars.lexicographicallyPrecedes(lhs.key.unicodeScalars)
        }?.key ?? ""
    }

    public static func localYear(_ timestamp: Int64, calendar: Calendar) -> Int {
        calendar.component(.year, from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
    }
}
