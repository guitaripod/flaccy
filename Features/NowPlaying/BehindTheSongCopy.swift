import FlaccyCore
import Foundation

/// The words of Behind the Song under the player, shared by the iPhone, the iPad and the Mac so each card reads the
/// same everywhere.
nonisolated enum BehindTheSongCopy {

    static var sectionTitle: String { String(localized: "Behind the Song") }

    static func title(_ card: BehindTheSongCard) -> String {
        switch card {
        case .lyrics: String(localized: "Lyrics")
        case .you: String(localized: "You and This Song")
        case .sound: String(localized: "Signal Path")
        case .artist: String(localized: "About the Artist")
        case .credits: String(localized: "Credits")
        case .upNext: String(localized: "Up Next")
        }
    }

    static func symbol(_ card: BehindTheSongCard) -> String {
        switch card {
        case .lyrics: "quote.bubble"
        case .you: "heart.text.square"
        case .sound: "waveform.path"
        case .artist: "music.microphone"
        case .credits: "list.bullet.rectangle"
        case .upNext: "text.line.first.and.arrowtriangle.forward"
        }
    }

    /// The card's big line about the person and the song.
    static func headline(_ standing: SongListeningStanding, artist: String) -> String {
        switch standing {
        case .firstListen: String(localized: "Your first listen")
        case .mostPlayed: String(localized: "Your most played song")
        case .ranked(let rank, _): String(localized: "Your #\(rank) most played song")
        case .artistFavorite: String(localized: "Your favorite by \(artist)")
        case .played(let plays): String(localized: "\(plays) plays")
        }
    }

    /// The line under the headline: how many plays and how long they add up to, without the count when the
    /// headline already is the count, and what Flaccy does from here on for a song never played before.
    static func tally(_ standing: SongListeningStanding, plays: Int, seconds: Int64) -> String? {
        guard plays > 0 else { return firstListenDetail }
        let time = seconds >= 60 ? String(localized: "\(listened(seconds: seconds)) listened") : nil
        if case .played = standing { return time }
        let count = String(localized: "\(plays) plays")
        return time.map { count + " \u{00B7} " + $0 } ?? count
    }

    static func listened(seconds: Int64) -> String {
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds >= 3600 ? [.hours, .minutes] : [.minutes]
        return Duration.seconds(seconds).formatted(.units(allowed: units, width: .abbreviated))
    }

    static func firstPlayed(_ timestamp: Int64, now: Date = Date()) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        return String(localized: "First played \(date.formatted(date: .long, time: .omitted))")
    }

    static func lastPlayed(_ timestamp: Int64, now: Date = Date()) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        let ago = RelativeDateTimeFormatter().localizedString(for: date, relativeTo: now)
        return String(localized: "Last played \(ago)")
    }

    static var firstListenDetail: String {
        String(localized: "Flaccy counts every play from here on, even offline.")
    }

    static func peakYear(_ year: ArtistYearPlays) -> String {
        String(localized: "Played most in \(String(year.year))")
    }

    static func artistStanding(_ notes: BehindTheSongArtist) -> String? {
        guard notes.plays > 0 else { return nil }
        if let rank = notes.rank, rank == 1 { return String(localized: "Your most played artist") }
        if let rank = notes.rank, rank <= ArtistListening.namedRankLimit {
            return String(localized: "Your #\(rank) most played artist")
        }
        return String(localized: "\(notes.plays) plays")
    }

    static func artistLibrary(_ notes: BehindTheSongArtist) -> String? {
        var parts: [String] = []
        if notes.songs > 0 { parts.append(String(localized: "\(notes.songs) songs")) }
        if notes.albums > 0 { parts.append(String(localized: "\(notes.albums) albums")) }
        if let year = notes.firstYear { parts.append(String(localized: "Since \(String(year))")) }
        return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
    }

    static var openArtist: String { String(localized: "Open Artist") }
    static var openLyrics: String { String(localized: "Open Lyrics") }
    static var openQueue: String { String(localized: "Open Queue") }
    @MainActor static var getInfo: String { TrackInfoCopy.menuTitle }
    static var backToPlayer: String { String(localized: "Back to Player") }

    static func moreInQueue(_ count: Int) -> String {
        String(localized: "\(count) more in the queue")
    }

    static func role(_ role: CreditRole) -> String {
        switch role {
        case .performer: String(localized: "Performed by")
        case .albumArtist: String(localized: "Album Artist")
        case .album: String(localized: "Album")
        case .track: String(localized: "Track")
        case .disc: String(localized: "Disc")
        case .released: String(localized: "Released")
        case .genre: String(localized: "Genre")
        case .file: String(localized: "File")
        case .size: String(localized: "Size")
        case .length: String(localized: "Length")
        case .source: String(localized: "Plays From")
        }
    }

    static func value(_ value: CreditValue) -> String {
        switch value {
        case .text(let text): return text
        case .position(let number, let total?): return String(localized: "\(number) of \(total)")
        case .position(let number, nil): return number.formatted()
        case .year(let year): return String(year)
        case let .file(codec, bitDepth, sampleRate, channels):
            var parts = [codec]
            if let bitDepth { parts.append(String(localized: "\(bitDepth)-bit")) }
            if let sampleRate { parts.append(kilohertz(sampleRate)) }
            if let channels { parts.append(channelName(channels)) }
            return parts.joined(separator: " \u{00B7} ")
        case .bytes(let bytes): return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        case .seconds(let seconds): return Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
        }
    }

    static func kilohertz(_ hertz: Int) -> String {
        let value = BehindTheSong.kilohertz(hertz)
        return String(localized: "\(value.formatted(.number.precision(.fractionLength(0...1)))) kHz")
    }

    static func channelName(_ channels: Int) -> String {
        switch channels {
        case 1: String(localized: "Mono")
        case 2: String(localized: "Stereo")
        default: String(localized: "\(channels) channels")
        }
    }

    static func upNextLine(_ track: Track) -> String {
        track.artist
    }

    static func timelineLabel(_ years: [ArtistYearPlays]) -> String {
        let parts = years.map { String(localized: "\(String($0.year)) — \($0.plays) plays") }
        return String(localized: "Plays by year") + ", " + parts.joined(separator: ", ")
    }
}
