import FlaccyCore
import Foundation

/// The words of an album's page on the iPhone, the iPad and the Mac.
nonisolated extension DiscoverCopy {

    /// A line of the page's details: "Producer" and who.
    struct Fact: Hashable, Sendable {
        let name: String
        let value: String
    }

    static func title(of section: Discover.Section, for album: Discover.Album, artist: String?) -> String {
        switch section {
        case .you: String(localized: "You and \(artist ?? album.credit)")
        case .critics: String(localized: "Critics")
        case .tracks: String(localized: "Songs")
        case .story: String(localized: "The Story")
        case .people: String(localized: "Who Made It")
        case .world: String(localized: "Around the World")
        case .honours: String(localized: "Honors")
        case .details: String(localized: "Details")
        case .more: moreBy(artist ?? album.credit)
        case .near: String(localized: "Heard With It")
        }
    }

    /// "12 October 2007", "Album", "10 songs" and "42 min", as much of it as is known.
    static func facts(_ album: Discover.Album, _ details: Discover.AlbumDetails?) -> [String] {
        let count = details.map(\.tracks.count).flatMap { $0 > 0 ? $0 : nil } ?? album.songs
        return ([album.date.isEmpty ? "" : date(album.date), kind(album.kind)] + length(songs: count, seconds: details?.seconds ?? 0))
            .filter { !$0.isEmpty }
    }

    /// Facts on one line, and half of them on a second where `fits` says that one is too narrow, so none is broken in two.
    static func line(_ facts: [String], fits: (String) -> Bool) -> String {
        let line = facts.joinedByDots()
        guard facts.count > 2, !fits(line) else { return line }
        let half = (facts.count + 1) / 2
        return [facts.prefix(half), facts.dropFirst(half)].map { $0.joinedByDots() }.joined(separator: "\n")
    }

    /// Where the album stands with the person: "In Your Library", "You have 4 of 10 songs", "On Your Wantlist".
    static func standing(_ place: Discover.Place, of songs: Int) -> String? {
        switch place {
        case .owned: inYourLibrary
        case .held: youOwnThis
        case .part(let have): String(localized: "You have \(have) of \(songs) songs")
        case .wanted: onYourWantlist
        case .none: nil
        }
    }

    /// "214 plays · 6 of 9 albums in your library".
    static func history(_ standing: Discover.Standing, owned: Int, of works: Int) -> String {
        [
            standing.plays > 0 ? ArtistPageCopy.plays(standing.plays) : nil,
            works > 0 ? String(localized: "\(owned) of \(works) albums in your library") : nil,
        ].compactMap(\.self).joinedByDots()
    }

    /// What stands under a song's title: who guests on it, or who wrote it.
    static func under(_ song: Discover.Song, namesWriters: Bool) -> String {
        guard song.credit.isEmpty else { return song.credit }
        guard namesWriters, !song.writers.isEmpty else { return "" }
        return String(localized: "Written by \(song.writers.map(whole).formatted(.list(type: .and, width: .narrow)))")
    }

    /// A name that does not break between its words, unless it is so long that it has to.
    private static func whole(_ name: String) -> String {
        name.count > 28 ? name : name.replacing(" ", with: "\u{00A0}")
    }

    static func part(_ kind: Discover.StoryPart.Kind) -> String {
        switch kind {
        case .background: String(localized: "Background")
        case .recording: String(localized: "Recording")
        case .music: String(localized: "Music")
        case .artwork: String(localized: "Artwork")
        case .reception: String(localized: "Reception")
        case .legacy: String(localized: "Legacy")
        }
    }

    static func part(_ part: Discover.Credit.Part) -> String {
        switch part {
        case .player: String(localized: "Musicians")
        case .guest: String(localized: "Guests")
        case .desk: String(localized: "Production and Artwork")
        }
    }

    /// "3× Platinum", "Gold".
    static func award(_ certification: Discover.Certification) -> String {
        let name = switch certification.award {
        case "diamond": String(localized: "Diamond")
        case "platinum": String(localized: "Platinum")
        case "gold": String(localized: "Gold")
        case "silver": String(localized: "Silver")
        default: certification.award.localizedCapitalized
        }
        return certification.times > 1 ? "\(certification.times.formatted())\u{00D7} \(name)" : name
    }

    /// A country's flag, by its two letters.
    static func flag(_ country: String) -> String {
        let letters = country.uppercased().unicodeScalars.compactMap { UnicodeScalar(0x1F1E6 + $0.value - 65) }
        return letters.count == 2 ? String(String.UnicodeScalarView(letters)) : ""
    }

    /// "The 200 Best Albums of the 2000s · No. 4 · 2009".
    static func line(of honour: Discover.Honour) -> String {
        [
            honour.what, honour.place > 0 ? String(localized: "No. \(honour.place)") : "", honour.what.contains(honour.year) ? "" : Int(honour.year)?.asYear() ?? honour.year,
        ].filter { !$0.isEmpty }.joinedByDots()
    }

    static func facts(of album: Discover.Album, _ details: Discover.AlbumDetails, in world: Discover.World?) -> [Fact] {
        let genres = world.map { world in album.genres.map { world.catalog.genres[$0].name } } ?? []
        return [
            (String(localized: "Released"), album.date.isEmpty ? "" : date(album.date)),
            (String(localized: "Genre"), genres.formatted(.list(type: .and, width: .narrow))),
            (String(localized: "Recorded"), details.recorded),
            (String(localized: "Studio"), details.studios.joined(separator: "\n")),
            (String(localized: "Label"), details.labels.formatted(.list(type: .and, width: .narrow))),
            (String(localized: "Producer"), details.producers.formatted(.list(type: .and, width: .narrow))),
            (String(localized: "Songwriter"), details.songwriters.formatted(.list(type: .and, width: .narrow))),
            (String(localized: "Length"), details.seconds > 0 ? ArtistPageCopy.duration(TimeInterval(details.seconds)) : ""),
            (String(localized: "Editions"), details.editions > 1 ? details.editions.formatted() : ""),
        ].filter { !$0.1.isEmpty }.map { Fact(name: $0.0, value: $0.1) }
    }

    /// "4:56".
    static func clock(_ seconds: Int) -> String {
        let duration = Duration.seconds(seconds)
        return seconds >= 3600 ? duration.formatted(.time(pattern: .hourMinuteSecond)) : duration.formatted(.time(pattern: .minuteSecond))
    }
}
