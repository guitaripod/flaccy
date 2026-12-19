import Foundation

/// One card of Behind the Song, the column of cards under the player on every client. Raw values are stable identifiers the
/// clients use for accessibility and debug routes.
public enum BehindTheSongCard: String, CaseIterable, Sendable, Hashable {
    case lyrics
    case you
    case sound
    case artist
    case credits
    case upNext
}

/// What the client knows about the song playing, enough to choose the cards worth showing.
public struct BehindTheSongInputs: Sendable, Equatable {
    public var hasLyrics: Bool
    public var hasSoundPath: Bool
    public var artist: String
    public var upNextCount: Int

    public init(hasLyrics: Bool, hasSoundPath: Bool, artist: String, upNextCount: Int) {
        self.hasLyrics = hasLyrics
        self.hasSoundPath = hasSoundPath
        self.artist = artist
        self.upNextCount = upNextCount
    }
}

/// A line of the Credits card: who or what, and the fact.
public enum CreditRole: String, CaseIterable, Sendable, Hashable {
    case performer
    case albumArtist
    case album
    case track
    case disc
    case released
    case genre
    case file
    case size
    case length
    case source
}

/// A credit's fact, typed so each client words and formats it in its own language.
public enum CreditValue: Sendable, Equatable, Hashable {
    case text(String)
    case position(Int, of: Int?)
    case year(Int)
    case file(codec: String, bitDepth: Int?, sampleRate: Int?, channels: Int?)
    case bytes(Int64)
    case seconds(Int)
}

public struct CreditLine: Sendable, Equatable, Hashable {
    public var role: CreditRole
    public var value: CreditValue

    public init(_ role: CreditRole, _ value: CreditValue) {
        self.role = role
        self.value = value
    }
}

/// Everything the Credits card may say about a song, as the client's library has it.
public struct SongCreditFacts: Sendable, Equatable {
    public var artist: String
    public var album: String
    public var albumArtist: String?
    public var trackNumber: Int
    public var trackCount: Int?
    public var discNumber: Int?
    public var discCount: Int?
    public var year: Int?
    public var genre: String?
    public var codec: String?
    public var bitDepth: Int?
    public var sampleRate: Int?
    public var channels: Int?
    public var bytes: Int64?
    public var seconds: Int
    /// The Flaccy Server or other server the song plays from; nil for a file on this device.
    public var server: String?

    public init(
        artist: String,
        album: String,
        albumArtist: String? = nil,
        trackNumber: Int = 0,
        trackCount: Int? = nil,
        discNumber: Int? = nil,
        discCount: Int? = nil,
        year: Int? = nil,
        genre: String? = nil,
        codec: String? = nil,
        bitDepth: Int? = nil,
        sampleRate: Int? = nil,
        channels: Int? = nil,
        bytes: Int64? = nil,
        seconds: Int = 0,
        server: String? = nil
    ) {
        self.artist = artist
        self.album = album
        self.albumArtist = albumArtist
        self.trackNumber = trackNumber
        self.trackCount = trackCount
        self.discNumber = discNumber
        self.discCount = discCount
        self.year = year
        self.genre = genre
        self.codec = codec
        self.bitDepth = bitDepth
        self.sampleRate = sampleRate
        self.channels = channels
        self.bytes = bytes
        self.seconds = seconds
        self.server = server
    }
}

/// A few lines of the lyrics seen through the Lyrics card's slot: the line before the one being sung, that line and
/// the ones after it.
public struct LyricsWindow: Sendable, Equatable {
    public var lines: [String]
    /// The line being sung within `lines`; `nil` before the first line and for lyrics without timing.
    public var current: Int?
    /// Which sung line the window rests on, -1 before the first, so a card redraws only when it moves.
    public var position: Int
    public var synced: Bool

    public init(lines: [String], current: Int?, position: Int, synced: Bool) {
        self.lines = lines
        self.current = current
        self.position = position
        self.synced = synced
    }

    /// Whether a line shows at full strength: the one being sung, the first before the song reaches it, and every
    /// line of lyrics without timing.
    public func isLit(_ index: Int) -> Bool {
        guard synced else { return true }
        return current.map { $0 == index } ?? (index == 0)
    }
}

/// Behind the Song, the cards under the player: which cards show for the song playing, in which order, and what its Credits
/// card says. Mirrors `linux/shared/src/behind_the_song.rs`; the tests assert the same cases.
public enum BehindTheSong {

    /// The longest year a release may carry; anything past it is a typo.
    public static let latestYear = 2999

    /// The cards for a song: its lyrics first when there are any, then the person's own history with it, how it
    /// reaches them, its artist, its credits and what plays after it, each only when it has something to say.
    public static func cards(_ inputs: BehindTheSongInputs) -> [BehindTheSongCard] {
        var cards: [BehindTheSongCard] = []
        if inputs.hasLyrics { cards.append(.lyrics) }
        cards.append(.you)
        if inputs.hasSoundPath { cards.append(.sound) }
        if !trimmed(inputs.artist).isEmpty { cards.append(.artist) }
        cards.append(.credits)
        if inputs.upNextCount > 0 { cards.append(.upNext) }
        return cards
    }

    /// The Credits card's lines, each only when the library knows it: who performs it, the release's own credit when
    /// it differs, the album, the song's place on it, the release year and genre, the file, and where it plays from.
    public static func credits(_ facts: SongCreditFacts) -> [CreditLine] {
        var lines: [CreditLine] = []
        let artist = trimmed(facts.artist)
        if !artist.isEmpty { lines.append(CreditLine(.performer, .text(artist))) }
        if let credit = facts.albumArtist.map(trimmed), !credit.isEmpty, credit.lowercased() != artist.lowercased() {
            lines.append(CreditLine(.albumArtist, .text(credit)))
        }
        let album = trimmed(facts.album)
        if !album.isEmpty { lines.append(CreditLine(.album, .text(album))) }
        if facts.trackNumber > 0 {
            lines.append(CreditLine(.track, .position(facts.trackNumber, of: total(facts.trackCount, atLeast: facts.trackNumber))))
        }
        if let disc = facts.discNumber, disc > 0, disc > 1 || (facts.discCount ?? 0) > 1 {
            lines.append(CreditLine(.disc, .position(disc, of: total(facts.discCount, atLeast: disc))))
        }
        if let year = facts.year, (1000...latestYear).contains(year) {
            lines.append(CreditLine(.released, .year(year)))
        }
        if let genre = facts.genre.map(trimmed), !genre.isEmpty {
            lines.append(CreditLine(.genre, .text(genre)))
        }
        if let codec = facts.codec.map(trimmed), !codec.isEmpty {
            lines.append(CreditLine(.file, .file(
                codec: codec.uppercased(),
                bitDepth: facts.bitDepth.flatMap { $0 > 0 ? $0 : nil },
                sampleRate: facts.sampleRate.flatMap { $0 > 0 ? $0 : nil },
                channels: facts.channels.flatMap { $0 > 0 ? $0 : nil }
            )))
        }
        if let bytes = facts.bytes, bytes > 0 { lines.append(CreditLine(.size, .bytes(bytes))) }
        if facts.seconds > 0 { lines.append(CreditLine(.length, .seconds(facts.seconds))) }
        if let server = facts.server.map(trimmed), !server.isEmpty {
            lines.append(CreditLine(.source, .text(server)))
        }
        return lines
    }

    /// How many lines the Lyrics card shows at once.
    public static let lyricsWindowSize = 4

    /// The fewest slots the You card's year chart is drawn in, so two or three years read as slim bars at the
    /// timeline's recent end rather than blocks across the card.
    public static let yearChartMinimumSlots = 6

    /// How many slots the year chart has for `count` years: one per year, never fewer than the minimum. The years
    /// fill the last slots, the newest at the trailing edge, and the slots before them are drawn as empty ticks.
    public static func yearChartSlots(forYears count: Int) -> Int {
        max(count, yearChartMinimumSlots)
    }

    /// The Lyrics card's lines at `time` on the song's own clock: interludes and empty lines are skipped, the window
    /// starts one line before the one being sung, and lyrics without timing show their opening lines.
    public static func lyricsWindow(_ document: LyricsDocument, at time: Double) -> LyricsWindow {
        guard document.hasSynced else {
            let opening = (document.plain ?? "").split(whereSeparator: \.isNewline)
                .map { trimmed(String($0)) }
                .filter { !$0.isEmpty }
                .prefix(lyricsWindowSize)
            return LyricsWindow(lines: Array(opening), current: nil, position: 0, synced: false)
        }
        let sung = document.lines.indices.filter { !document.lines[$0].isInterlude && !trimmed(document.lines[$0].text).isEmpty }
        let position = document.primaryIndex(at: time).map { index in sung.lastIndex { $0 <= index } ?? -1 } ?? -1
        let start = max(position - 1, 0)
        let lines = sung[min(start, sung.count)..<min(start + lyricsWindowSize, sung.count)].map { document.lines[$0].text }
        return LyricsWindow(lines: lines, current: position >= 0 ? position - start : nil, position: position, synced: true)
    }

    /// A sample rate as people read it: "44.1 kHz", "96 kHz", "352.8 kHz". The decimal separator is the client's to
    /// localise; this returns the kilohertz value with at most one decimal.
    public static func kilohertz(_ hertz: Int) -> Double {
        (Double(hertz) / 100).rounded() / 10
    }

    private static func total(_ count: Int?, atLeast number: Int) -> Int? {
        guard let count, count >= number, count > 1 else { return nil }
        return count
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
