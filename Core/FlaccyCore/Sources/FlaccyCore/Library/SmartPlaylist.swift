import Foundation

/// A song's facts a smart playlist's rules read. Each client builds these from its own library rows; the rules never touch
/// a database. `key` identifies the song (its file URL on Apple, its path on Linux) and breaks every tie.
/// Mirrors `SmartSong` in `linux/library/src/smart_playlist.rs`.
public struct SmartSong: Sendable, Equatable {
    public let key: String
    public let title: String
    public let artist: String
    public let album: String
    public let albumArtist: String?
    public let genre: String?
    public let year: Int?
    public let plays: Int
    public let duration: Double
    public let dateAdded: Int64
    public let lastPlayed: Int64?
    public let loved: Bool
    public let lossless: Bool
    public let disc: Int?
    public let track: Int

    public init(
        key: String, title: String, artist: String, album: String, albumArtist: String?, genre: String?, year: Int?,
        plays: Int, duration: Double, dateAdded: Int64, lastPlayed: Int64?, loved: Bool, lossless: Bool, disc: Int?, track: Int
    ) {
        self.key = key
        self.title = title
        self.artist = artist
        self.album = album
        self.albumArtist = albumArtist
        self.genre = genre
        self.year = year
        self.plays = plays
        self.duration = duration
        self.dateAdded = dateAdded
        self.lastPlayed = lastPlayed
        self.loved = loved
        self.lossless = lossless
        self.disc = disc
        self.track = track
    }

    /// The credit the album is filed under: its album artist, or the song's artist when it has none.
    public var credit: String {
        guard let albumArtist, !albumArtist.isEmpty else { return artist }
        return albumArtist
    }

    /// The year an `albumInfo.year` text names: its first four digits when they start it ("1999", "1999-05-01").
    public static func year(fromText text: String?) -> Int? {
        guard let text else { return nil }
        let digits = SmartText.trimmed(text).prefix(4)
        guard digits.count == 4, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(digits)
    }
}

public enum SmartField: String, Codable, Sendable, CaseIterable {
    case title, artist, album, albumArtist, genre, year, plays, duration, dateAdded, lastPlayed, loved, lossless

    public enum Kind: Sendable { case text, number, date, flag }

    public var kind: Kind {
        switch self {
        case .title, .artist, .album, .albumArtist, .genre: .text
        case .year, .plays, .duration: .number
        case .dateAdded, .lastPlayed: .date
        case .loved, .lossless: .flag
        }
    }

    /// The operators a condition on this field can use, the first being the one a new condition starts with.
    public var operators: [SmartOperator] {
        switch kind {
        case .text: [.contains, .doesNotContain, .is, .isNot, .beginsWith, .endsWith]
        case .number: [.is, .isNot, .greaterThan, .lessThan, .between]
        case .date: [.inTheLast, .notInTheLast]
        case .flag: [.isTrue, .isFalse]
        }
    }
}

public enum SmartOperator: String, Codable, Sendable {
    case contains, doesNotContain, `is`, isNot, beginsWith, endsWith
    case greaterThan, lessThan, between
    case inTheLast, notInTheLast
    case isTrue, isFalse
}

public enum SmartDateUnit: String, Codable, Sendable, CaseIterable {
    case days, weeks, months

    /// A month is thirty days, so a rule reads the same on every day of the year.
    public var seconds: Int64 {
        switch self {
        case .days: 86_400
        case .weeks: 604_800
        case .months: 2_592_000
        }
    }
}

/// One rule. `text` is a text field's value, `number` a number field's value, its lower bound for `between` or a date
/// rule's count of `unit`s; `upper` is the upper bound for `between`. Duration is in minutes.
public struct SmartCondition: Codable, Sendable, Equatable {
    public var field: SmartField
    public var op: SmartOperator
    public var text: String?
    public var number: Double?
    public var upper: Double?
    public var unit: SmartDateUnit?

    public init(
        field: SmartField, op: SmartOperator, text: String? = nil, number: Double? = nil, upper: Double? = nil,
        unit: SmartDateUnit? = nil
    ) {
        self.field = field
        self.op = op
        self.text = text
        self.number = number
        self.upper = upper
        self.unit = unit
    }

    public func matches(_ song: SmartSong, now: Int64) -> Bool {
        switch field.kind {
        case .text: matchesText(Self.text(of: field, in: song))
        case .number: matchesNumber(Self.number(of: field, in: song))
        case .date: matchesDate(field == .dateAdded ? song.dateAdded : song.lastPlayed, now: now)
        case .flag: (field == .loved ? song.loved : song.lossless) == (op == .isTrue)
        }
    }

    private static func text(of field: SmartField, in song: SmartSong) -> String {
        switch field {
        case .title: song.title
        case .artist: song.artist
        case .album: song.album
        case .albumArtist: song.credit
        default: song.genre ?? ""
        }
    }

    private static func number(of field: SmartField, in song: SmartSong) -> Double? {
        switch field {
        case .year: song.year.map(Double.init)
        case .plays: Double(song.plays)
        default: song.duration / 60
        }
    }

    private func matchesText(_ value: String) -> Bool {
        let have = Array(SmartText.fold(value).utf8)
        let want = Array(SmartText.fold(text ?? "").utf8)
        switch op {
        case .contains: return SmartText.contains(have, want)
        case .doesNotContain: return want.isEmpty || !SmartText.contains(have, want)
        case .is: return have == want
        case .isNot: return have != want
        case .beginsWith: return have.starts(with: want)
        case .endsWith: return have.reversed().starts(with: want.reversed())
        default: return false
        }
    }

    private func matchesNumber(_ value: Double?) -> Bool {
        guard let value, let number else { return op == .isNot && number != nil }
        switch op {
        case .is: return value == number
        case .isNot: return value != number
        case .greaterThan: return value > number
        case .lessThan: return value < number
        case .between:
            guard let upper else { return false }
            return value >= min(number, upper) && value <= max(number, upper)
        default: return false
        }
    }

    private func matchesDate(_ value: Int64?, now: Int64) -> Bool {
        guard let number, let unit else { return false }
        let since = now - Int64(number) * unit.seconds
        let recent = value.map { $0 >= since } ?? false
        return op == .inTheLast ? recent : !recent
    }
}

public enum SmartSelection: String, Codable, Sendable, CaseIterable {
    case random, title, album, artist, mostPlayed, leastPlayed, recentlyAdded, recentlyPlayed, leastRecentlyPlayed
}

public enum SmartLimitUnit: String, Codable, Sendable, CaseIterable {
    case songs, minutes, hours
}

/// Keeps only the first `count` songs, or as many as fit in `count` minutes or hours, in the order `by` picks them.
public struct SmartLimit: Codable, Sendable, Equatable {
    public var count: Int
    public var unit: SmartLimitUnit
    public var by: SmartSelection

    public init(count: Int, unit: SmartLimitUnit, by: SmartSelection) {
        self.count = count
        self.unit = unit
        self.by = by
    }
}

/// A smart playlist's rules: which songs match, and how many to keep. `seed` fixes a random selection until the rules
/// are saved again, so the playlist does not reshuffle every time the library changes.
public struct SmartPlaylistRules: Codable, Sendable, Equatable {
    public enum Match: String, Codable, Sendable { case all, any }

    public var match: Match
    public var conditions: [SmartCondition]
    public var limit: SmartLimit?
    public var seed: UInt64

    public init(match: Match = .all, conditions: [SmartCondition] = [], limit: SmartLimit? = nil, seed: UInt64 = 0) {
        self.match = match
        self.conditions = conditions
        self.limit = limit
        self.seed = seed
    }

    public func matches(_ song: SmartSong, now: Int64) -> Bool {
        guard !conditions.isEmpty else { return true }
        switch match {
        case .all: return conditions.allSatisfy { $0.matches(song, now: now) }
        case .any: return conditions.contains { $0.matches(song, now: now) }
        }
    }

    /// The playlist's songs in the order it plays them: the matching songs by artist, album, disc and track, or, with a
    /// limit, the ones the limit keeps in the order it picked them.
    public func songs(from library: [SmartSong], now: Int64) -> [SmartSong] {
        let matching = library.filter { matches($0, now: now) }
        guard let limit else { return SmartOrder.sorted(matching, steps: Self.libraryOrder) }
        let picked = SmartOrder.sorted(matching, by: limit.by, seed: seed)
        switch limit.unit {
        case .songs:
            return Array(picked.prefix(max(limit.count, 0)))
        case .minutes, .hours:
            let budget = Double(limit.count) * (limit.unit == .minutes ? 60 : 3600)
            var total = 0.0
            var kept: [SmartSong] = []
            for song in picked {
                guard total + song.duration <= budget else { break }
                total += song.duration
                kept.append(song)
            }
            return kept
        }
    }

    public func encoded() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    public static func decoded(_ text: String) -> SmartPlaylistRules? {
        try? JSONDecoder().decode(SmartPlaylistRules.self, from: Data(text.utf8))
    }

    static var libraryOrder: [SmartOrder.Step] {
        [
            .text(\.credit), .text(\.album), .value { SmartOrder.ascending($0.disc ?? 0, $1.disc ?? 0) },
            .value { SmartOrder.ascending($0.track, $1.track) }, .text(\.title),
        ]
    }
}

/// The orders a limit picks songs in. Every order ends on the song's key, so two clients holding the same songs keep
/// the same ones.
enum SmartOrder {
    /// One tie-break of an order: a text the songs compare folded (`SmartText.fold`), or a comparison of their values.
    enum Step {
        case text(KeyPath<SmartSong, String>)
        case value((SmartSong, SmartSong) -> ComparisonResult)
    }

    static func sorted(_ songs: [SmartSong], by selection: SmartSelection, seed: UInt64) -> [SmartSong] {
        if selection == .random {
            let ranks = Dictionary(songs.map { ($0.key, SmartRandom.rank($0.key, seed: seed)) }, uniquingKeysWith: { a, _ in a })
            return sorted(songs, steps: [.value { ascending(ranks[$0.key] ?? 0, ranks[$1.key] ?? 0) }])
        }
        return sorted(songs, steps: steps(selection))
    }

    private static func steps(_ selection: SmartSelection) -> [Step] {
        switch selection {
        case .random, .title: [.text(\.title), .text(\.artist)]
        case .album: [.text(\.album), .value { ascending($0.disc ?? 0, $1.disc ?? 0) }, .value { ascending($0.track, $1.track) }]
        case .artist: [.text(\.artist), .text(\.album), .value { ascending($0.track, $1.track) }]
        case .mostPlayed: [.value { ascending($1.plays, $0.plays) }]
        case .leastPlayed: [.value { ascending($0.plays, $1.plays) }]
        case .recentlyAdded: [.value { ascending($1.dateAdded, $0.dateAdded) }]
        case .recentlyPlayed: [.value { ascending($1.lastPlayed ?? Int64.min, $0.lastPlayed ?? Int64.min) }]
        case .leastRecentlyPlayed: [.value { ascending($0.lastPlayed ?? Int64.min, $1.lastPlayed ?? Int64.min) }]
        }
    }

    /// Sorts by `steps`, then by key. Each distinct text is folded once up front rather than in every comparison (an
    /// album's title and credit repeat on every one of its songs), which is what lets a whole library sort in
    /// milliseconds.
    static func sorted(_ songs: [SmartSong], steps: [Step]) -> [SmartSong] {
        let paths = steps.compactMap { step -> KeyPath<SmartSong, String>? in
            if case .text(let path) = step { path } else { nil }
        }
        var folds: [String: [UInt8]] = [:]
        let keyed = songs.map { song in
            let texts = paths.map { path in
                let text = song[keyPath: path]
                if let known = folds[text] { return known }
                let folded = Array(SmartText.fold(text).utf8)
                folds[text] = folded
                return folded
            }
            return Keyed(song: song, texts: texts, key: Array(song.key.utf8))
        }
        return keyed.sorted { precedes($0, $1, steps) }.map(\.song)
    }

    /// A song with the folded texts its order compares, in step order, and its key's bytes.
    private struct Keyed {
        let song: SmartSong
        let texts: [[UInt8]]
        let key: [UInt8]
    }

    private static func precedes(_ a: Keyed, _ b: Keyed, _ steps: [Step]) -> Bool {
        var text = 0
        for step in steps {
            let result: ComparisonResult
            switch step {
            case .text:
                result = bytes(a.texts[text], b.texts[text])
                text += 1
            case .value(let compare):
                result = compare(a.song, b.song)
            }
            if result != .orderedSame { return result == .orderedAscending }
        }
        return a.key.lexicographicallyPrecedes(b.key)
    }

    static func bytes(_ a: [UInt8], _ b: [UInt8]) -> ComparisonResult {
        a.lexicographicallyPrecedes(b) ? .orderedAscending : (b.lexicographicallyPrecedes(a) ? .orderedDescending : .orderedSame)
    }

    static func ascending<Value: Comparable>(_ a: Value, _ b: Value) -> ComparisonResult {
        a < b ? .orderedAscending : (a > b ? .orderedDescending : .orderedSame)
    }

}

/// A random order that a seed fixes: each song ranks by SplitMix64 of the seed mixed with the FNV-1a hash of its key.
enum SmartRandom {
    static func rank(_ key: String, seed: UInt64) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        var z = (seed ^ hash) &+ 0x9e37_79b9_7f4a_7c15
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }
}

/// How rules compare text: trimmed, lowercased, and with the accents music metadata carries folded away, so «Beyonce»
/// finds «Beyoncé» and «sigur ros» finds «Sigur Rós».
public enum SmartText {
    /// Folds scalar by scalar, never by grapheme, and drops combining accents (U+0300 to U+036F), so a song tagged with
    /// decomposed accents folds the same here as on Linux.
    public static func fold(_ text: String) -> String {
        if let ascii = foldedASCII(text) { return ascii }
        var out = String.UnicodeScalarView()
        for scalar in trimmed(text).unicodeScalars {
            if (0x300...0x36F).contains(scalar.value) { continue }
            if let folded = foldTable[scalar.value] {
                out.append(contentsOf: folded.unicodeScalars)
            } else if scalar.isASCII {
                out.append((0x41...0x5A).contains(scalar.value) ? Unicode.Scalar(UInt8(scalar.value) + 0x20) : scalar)
            } else {
                out.append(contentsOf: String(scalar).lowercased().unicodeScalars)
            }
        }
        return String(out)
    }

    /// The fold of text that is all ASCII, worked on its bytes: trimmed of white space (in ASCII, tab to carriage
    /// return and the space) and lowercased, which is all the full fold does to ASCII. Nil for any other text.
    private static func foldedASCII(_ text: String) -> String? {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf8.count)
        for byte in text.utf8 {
            guard byte < 0x80 else { return nil }
            bytes.append((0x41...0x5A).contains(byte) ? byte + 0x20 : byte)
        }
        let isSpace: (UInt8) -> Bool = { $0 == 0x20 || (0x09...0x0D).contains($0) }
        guard let first = bytes.firstIndex(where: { !isSpace($0) }), let last = bytes.lastIndex(where: { !isSpace($0) }) else {
            return ""
        }
        return String(decoding: bytes[first...last], as: UTF8.self)
    }

    /// The text without the Unicode white space (`White_Space`) at either end, as Rust's `str::trim` cuts it.
    static func trimmed(_ text: String) -> String {
        let scalars = Array(text.unicodeScalars)
        guard let first = scalars.firstIndex(where: { !$0.properties.isWhitespace }),
              let last = scalars.lastIndex(where: { !$0.properties.isWhitespace })
        else { return "" }
        var out = String.UnicodeScalarView()
        out.append(contentsOf: scalars[first...last])
        return String(out)
    }

    /// Whether `needle` occurs in `haystack`, byte for byte; an empty needle occurs everywhere.
    static func contains(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
        guard !needle.isEmpty else { return true }
        guard needle.count <= haystack.count else { return false }
        for start in 0...(haystack.count - needle.count) where haystack[start..<(start + needle.count)].elementsEqual(needle) {
            return true
        }
        return false
    }

    /// `folded(_:)` for every scalar it folds, so a fold looks a scalar up instead of matching it against each case.
    private static let foldTable: [UInt32: String] = {
        var table: [UInt32: String] = [:]
        for value in UInt32(0x80)...UInt32(0x17F) {
            guard let scalar = Unicode.Scalar(value), let folded = folded(Character(scalar)) else { continue }
            table[value] = folded
        }
        return table
    }()

    private static func folded(_ character: Character) -> String? {
        switch character {
        case "à", "á", "â", "ã", "ä", "å", "ā", "ă", "ą", "À", "Á", "Â", "Ã", "Ä", "Å", "Ā", "Ă", "Ą": "a"
        case "è", "é", "ê", "ë", "ē", "ĕ", "ė", "ę", "ě", "È", "É", "Ê", "Ë", "Ē", "Ĕ", "Ė", "Ę", "Ě": "e"
        case "ì", "í", "î", "ï", "ī", "į", "ı", "Ì", "Í", "Î", "Ï", "Ī", "Į", "İ": "i"
        case "ò", "ó", "ô", "õ", "ö", "ø", "ō", "ő", "Ò", "Ó", "Ô", "Õ", "Ö", "Ø", "Ō", "Ő": "o"
        case "ù", "ú", "û", "ü", "ū", "ů", "ű", "ų", "Ù", "Ú", "Û", "Ü", "Ū", "Ů", "Ű", "Ų": "u"
        case "ý", "ÿ", "Ý", "Ÿ": "y"
        case "ñ", "ń", "ň", "Ñ", "Ń", "Ň": "n"
        case "ç", "ć", "č", "Ç", "Ć", "Č": "c"
        case "ś", "š", "ş", "Ś", "Š", "Ş": "s"
        case "ź", "ż", "ž", "Ź", "Ż", "Ž": "z"
        case "ł", "Ł": "l"
        case "đ", "ď", "Đ", "Ď": "d"
        case "ţ", "ť", "Ţ", "Ť": "t"
        case "ř", "Ř": "r"
        case "ğ", "Ğ": "g"
        case "ß": "ss"
        case "æ", "Æ": "ae"
        case "œ", "Œ": "oe"
        default: nil
        }
    }
}
