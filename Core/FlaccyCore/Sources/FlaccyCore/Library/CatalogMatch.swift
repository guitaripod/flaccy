import Foundation

/// Whether what an outside catalogue answers is what it was asked about.
///
/// MusicBrainz, Deezer, iTunes and Apple Music answer a search with the nearest thing they have. For a private recording,
/// a small band or a release they do not carry, that is somebody else's: The Band's "Greatest Hits" came back as Queen's,
/// and Umm Kulthum with the face of Fairuz. So no cover, year, portrait, preview or link is used before the answer's title
/// and artist agree with the question here, and an answer that does not is no answer.
///
/// Spelling decides nothing: case, accents, punctuation, "&" beside "and", a leading "The" and the words that only name an
/// edition are read past. A name in another script never agrees by itself, because a catalogue that cannot read a script
/// drops the name and answers with the title alone; it agrees once MusicBrainz lists it among the artist's names
/// (`Wanted.known(as:)`).
///
/// Mirrored in Rust as `linux/library/src/catalog_match.rs`; both halves are pinned by the same cases.
public enum CatalogMatch {

    /// How well two titles agree, the weakest first.
    public enum TitleMatch: Int, Comparable, Sendable {
        /// One is the other without its subtitle, without the artist's name in front of it, or the half of it in one script:
        /// "Legend" and "Legend: The Best of Bob Marley", "Gold" and "ABBA Gold".
        case loose
        /// The same once the brackets of one of them are gone: "1989" and "1989 (Taylor's Version)". Two that each say
        /// something else in theirs are two records: "Weezer (Blue Album)" and "Weezer (Green Album)".
        case bare
        /// The same once the words that only name an edition are gone.
        case clean
        /// The same as written.
        case written

        public static func < (lhs: TitleMatch, rhs: TitleMatch) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    /// How well two artists agree, the weakest first.
    public enum ArtistMatch: Int, Comparable, Sendable {
        /// One is credited with the other, or they share at least two words: "Nick Cave" and "Nick Cave & The Bad Seeds",
        /// "Hall & Oates" and "Daryl Hall & John Oates".
        case related
        /// The same name.
        case same

        public static func < (lhs: ArtistMatch, rhs: ArtistMatch) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    /// How well an answer agrees with the question, compared by its title first.
    public struct Agreement: Comparable, Sendable {
        public let title: TitleMatch
        public let artist: ArtistMatch

        public init(title: TitleMatch, artist: ArtistMatch) {
            self.title = title
            self.artist = artist
        }

        public static func < (lhs: Agreement, rhs: Agreement) -> Bool {
            (lhs.title, lhs.artist) < (rhs.title, rhs.artist)
        }
    }

    /// Whether `name` and `other` are one artist's name, however it is spelled. Stricter than what an album needs: sharing
    /// a member or a word is not enough to show one act the other's face.
    public static func isSameArtist(_ name: String, _ other: String) -> Bool {
        Artist(name).compared(to: Artist(other)) == .same
    }

    /// Whether `artist` is somebody a catalogue can be asked about. A name that stands in for a missing tag and a
    /// compilation's credit are nobody, though Last.fm has a biography of either.
    public static func isSomebody(_ artist: String) -> Bool {
        isKnownArtist(artist) && !isVariousArtists(artist)
    }

    private static func isKnownArtist(_ name: String) -> Bool {
        isKnown(name, besides: ["unknown", "unknownartist"])
    }

    private static func isVariousArtists(_ name: String) -> Bool {
        AlbumCredit.settled(LyricsText.trim(name)) == AlbumCredit.variousArtists
    }

    private static func isKnownTitle(_ title: String) -> Bool {
        isKnown(title, besides: ["unknown", "unknownalbum", "unknowntitle"])
    }

    private static func isKnown(_ name: String, besides standIns: Set<String>) -> Bool {
        let keys = keys(of: name)
        return !keys.isEmpty && standIns.isDisjoint(with: keys)
    }

    /// One album or song a catalogue is asked about.
    public struct Wanted: Sendable {

        private let text: String
        private let credit: String
        private let title: Title
        /// The one it is credited to, then every other name of theirs.
        fileprivate let artists: [Artist]

        /// Nil when there is nothing to go by: a song or album without a name or an artist, or filed under the names that
        /// stand in for a missing one. No catalogue is asked about those.
        public init?(title: String, artist: String) {
            guard isKnownTitle(title), isKnownArtist(artist) else { return nil }
            self.init(title, credit: artist, by: [Artist(artist)])
        }

        private init(_ text: String, credit: String, by artists: [Artist]) {
            self.text = LibraryHygiene.releaseTitle(text)
            self.credit = credit
            self.title = Title(text, by: artists)
            self.artists = artists
        }

        /// The artist it is credited to, without their guests.
        public var artist: String { ArtistNames.act(credit) }

        /// Whether `known(as:)` has told it more than the name it is credited to.
        public var isKnownByOtherNames: Bool { artists.count > 1 }

        /// The same record by an artist who also goes by `names`: in another script ("宇多田ヒカル" is "Hikaru Utada") or in
        /// another year ("Dixie Chicks" are "The Chicks").
        public func known(as names: [String]) -> Wanted {
            Wanted(text, credit: credit, by: artists + names.map(Artist.init))
        }

        /// Whether this is a compilation, which a catalogue files under no artist.
        public var isByVariousArtists: Bool { artists[0].isVarious }

        /// How well an answer called `title` and credited to any of `credits` agrees, or nil when it is something else.
        public func agreement(title: String, credits: [String]) -> Agreement? {
            let best = credits.compactMap { credit in
                let credit = Artist(credit)
                return artists.compactMap { $0.compared(to: credit) }.max()
            }.max()
            return best.flatMap { agreement(Title(title, by: artists), by: $0) }
        }

        /// How well an answer called `title` agrees when its artist does as well as `artist`, or nil when it is something
        /// else.
        fileprivate func agreement(_ title: Title, by artist: ArtistMatch) -> Agreement? {
            guard let titles = self.title.compared(to: title) else { return nil }
            let isEnough = switch titles {
            case .written, .clean: true
            case .bare: !isByVariousArtists
            case .loose: artist == .same && !isByVariousArtists
            }
            return isEnough ? Agreement(title: titles, artist: artist) : nil
        }

        /// The answer that agrees best, the first of equals. `reads` gives an answer's title and its credit, or nil for one
        /// that is no use.
        public func best<Answer>(_ found: [Answer], reads: (Answer) -> (title: String, credit: String)?) -> Answer? {
            var best: (agreement: Agreement, answer: Answer)?
            for answer in found {
                guard let read = reads(answer),
                      let agreement = agreement(title: read.title, credits: [read.credit]) else { continue }
                if best.map({ agreement > $0.agreement }) ?? true { best = (agreement, answer) }
            }
            return best?.answer
        }

        /// Whether one of `titles` is this record's, so an answer under another artist may still be it and the artist's
        /// other names are worth asking for.
        public func isTitled(asOneOf titles: [String]) -> Bool {
            !isByVariousArtists && titles.contains { title.compared(to: Title($0, by: artists)) != nil }
        }

        /// What to search a catalogue for, in the order to try it: the title as it is tagged, then without its brackets and
        /// edition where that is another title. A compilation is searched by its title alone, since every catalogue has its
        /// own word for its credit.
        public var searches: [String] {
            let own = LyricsText.trim(CatalogMatch.ownTitle(text, by: artists))
            let plain = plainTitle
            return (plain == own ? [own] : [own, plain]).map { isByVariousArtists ? $0 : "\(artist) \($0)" }
        }

        /// Its title without its brackets, its edition and the dots it trails off with, which some searches cannot read.
        public var plainTitle: String {
            let own = LyricsText.trim(CatalogMatch.ownTitle(text, by: artists))
            let bare = Array(withoutBrackets(cleaned(own)).unicodeScalars)
            let end = bare.lastIndex { !trailingSigns.contains($0) }.map { $0 + 1 } ?? 0
            let plain = LyricsText.string(bare[..<end])
            return keys(of: plain).isEmpty ? own : plain
        }
    }

    /// The songs of a library, kept so that the ones a title and an artist name are found without comparing them all: only
    /// the artists who share a name or a word with the one asked for are looked at, and an artist's titles are read the
    /// first time one of their songs is asked for.
    public struct Shelf: Sendable {

        private struct Act: Sendable {
            let artist: Artist
            var songs: [(index: Int, title: String)] = []
            var titles: [Title] = []
        }

        private var acts: [Act] = []
        private var named: [String: [Int]] = [:]
        private var asked: [String: [(act: Int, match: ArtistMatch)]] = [:]

        public init(_ songs: [(title: String, artist: String)]) {
            var known: [String: Int] = [:]
            for (index, song) in songs.enumerated() {
                let act = known[song.artist] ?? acts.count
                if act == acts.count {
                    known[song.artist] = act
                    acts.append(Act(artist: Artist(song.artist)))
                    for name in acts[act].artist.names { named[name, default: []].append(act) }
                }
                acts[act].songs.append((index, song.title))
            }
        }

        /// Every song that agrees with `title` by `artist`, by its index in the list this was made with, and how well.
        public mutating func songs(titled title: String, by artist: String) -> [(index: Int, agreement: Agreement)] {
            guard let wanted = Wanted(title: title, artist: artist) else { return [] }
            var found: [(index: Int, agreement: Agreement)] = []
            for (act, match) in acts(like: wanted.artists[0], credited: artist) {
                for (song, title) in zip(acts[act].songs, titles(of: act)) {
                    if let agreement = wanted.agreement(title, by: match) { found.append((song.index, agreement)) }
                }
            }
            return found
        }

        private mutating func acts(like artist: Artist, credited credit: String) -> [(act: Int, match: ArtistMatch)] {
            if let known = asked[credit] { return known }
            let close = Set(artist.names.flatMap { named[$0] ?? [] }).sorted()
            let agreeing = close.compactMap { act in artist.compared(to: acts[act].artist).map { (act, $0) } }
            asked[credit] = agreeing
            return agreeing
        }

        private mutating func titles(of act: Int) -> [Title] {
            if acts[act].titles.isEmpty {
                acts[act].titles = acts[act].songs.map { Title($0.title, by: [acts[act].artist]) }
            }
            return acts[act].titles
        }
    }

    private static let trailingSigns: Set<Unicode.Scalar> = [".", "\u{2026}", " "]

    /// A title in every way it is compared.
    fileprivate struct Title: Sendable {

        let written: [String]
        let clean: [String]
        let bare: [String]
        let loose: [String]

        /// `artists` are the names whose record it is said to be. One disc of a set goes by the name of the set.
        init(_ text: String, by artists: [Artist]) {
            let text = LibraryHygiene.releaseTitle(text)
            let cleaned = cleaned(ownTitle(text, by: artists))
            written = keys(of: text)
            clean = keys(of: cleaned, keeping: withoutEdition)
            bare = keys(of: withoutBrackets(cleaned), keeping: withoutEdition)
            loose = artists.compactMap { withoutArtist(cleaned, $0) }
                + (splitOffSubtitle(cleaned).map { keys(of: keepingNumbers($0.main, of: cleaned)) } ?? [])
                + partsByScript(cleaned).flatMap { keys(of: keepingNumbers($0, of: cleaned)) }
        }

        func compared(to other: Title) -> TitleMatch? {
            if meet(written, other.written) { return .written }
            if meet(clean, other.clean) { return .clean }
            if meet(bare, other.clean) || meet(clean, other.bare) { return .bare }
            return meet(loose, other.clean) || meet(clean, other.loose) ? .loose : nil
        }
    }

    /// `title` without the artist's name in front of it, as folders and some stores write it: "Fugees - The Score". An
    /// album named after its artist keeps its name where only an edition follows it.
    private static func ownTitle(_ title: String, by artists: [Artist]) -> String {
        guard let (main, rest) = splitOffSubtitle(title), !namesAnEdition(rest) else { return title }
        let name = keys(of: main)
        return artists.contains { meet(name, $0.whole) } ? rest : title
    }

    /// An artist's name in every way it is compared, its guests left out.
    fileprivate struct Artist: Sendable {

        let isVarious: Bool
        /// The whole name, and each half of one written in two scripts.
        let whole: [String]
        /// The name without its brackets, and each act a joint credit names.
        let joint: [String]
        let words: [String]

        init(_ credit: String) {
            let name = withArticleFirst(ArtistNames.act(credit))
            isVarious = isVariousArtists(name)
            whole = keys(of: name) + partsByScript(name).flatMap { keys(of: $0) }
            joint = keys(of: withoutGroups(name) { _ in true }) + joinedActs(name).flatMap { keys(of: $0) }
            words = CatalogMatch.words(of: name)
        }

        func compared(to other: Artist) -> ArtistMatch? {
            if isVarious || other.isVarious { return isVarious && other.isVarious ? .same : nil }
            if meet(whole, other.whole) { return .same }
            let isRelated = meet(joint, other.joint) || meet(whole, other.joint) || meet(joint, other.whole) || sharesWords(with: other)
            return isRelated ? .related : nil
        }

        /// Everything two names that agree have at least one of.
        fileprivate var names: Set<String> {
            Set(whole + joint + words.filter { $0.unicodeScalars.count > 1 })
        }

        /// Whether every word of the shorter name is in the longer one, and at least two of them have more than a letter:
        /// one word says too little, for "The Band" is not "Local Band".
        private func sharesWords(with other: Artist) -> Bool {
            let (shorter, longer) = words.count <= other.words.count ? (words, other.words) : (other.words, words)
            return shorter.count { $0.unicodeScalars.count > 1 } >= 2 && shorter.allSatisfy(longer.contains)
        }
    }

    private static func meet(_ some: [String], _ others: [String]) -> Bool {
        some.contains(where: others.contains)
    }

    /// `name` in every way it can be read, each run together without its spaces, the "and"s that join its words and the
    /// "The" it begins with. `kept` picks the words of each reading that count.
    private static func keys(of name: String, keeping kept: ([String]) -> [String] = { $0 }) -> [String] {
        var keys: [String] = []
        for words in readings(of: name) {
            let key = runTogether(kept(words))
            if !key.isEmpty, !keys.contains(key) { keys.append(key) }
        }
        return keys
    }

    /// The words of `name` with its punctuation read as word breaks, without the "and"s and the leading "The".
    private static func words(of name: String) -> [String] {
        readings(of: name).first ?? []
    }

    /// The words of every reading of `name`, without the "and"s and the leading "The". A name of nothing has one empty word.
    private static func readings(of name: String) -> [[String]] {
        LibrarySearch.folded([name])
            .split(separator: LibrarySearch.fieldBreak, omittingEmptySubsequences: false)
            .map { reading in
                let words = LibrarySearch.withoutAnds(reading)
                    .split(separator: LibrarySearch.space, omittingEmptySubsequences: false)
                    .map { String(decoding: $0, as: UTF8.self) }
                return words.count > 1 && words.first == "the" ? Array(words.dropFirst()) : words
            }
    }

    /// Words as one key. "Volume II" is "Vol. 2"; a name made only of signs keeps them, each in its plainest form: Ed
    /// Sheeran's "×" is sold as "x".
    private static func runTogether(_ words: [String]) -> String {
        if words.contains(where: { $0.unicodeScalars.contains(where: LibrarySearch.isAlphanumeric) }) {
            return inDigits(words).joined()
        }
        return LyricsText.string(words.joined().unicodeScalars.map { sign -> Unicode.Scalar in
            switch sign {
            case "\u{00D7}": "x"
            case "\u{2010}"..."\u{2015}", "\u{2212}": "-"
            default: sign
            }
        })
    }

    /// `words` with every number that says which of several releases this is in digits, behind the shortest form of its
    /// word: "Volume II", "Vol. Two" and "vol2" are all "vol" and "2".
    private static func inDigits(_ words: [String]) -> [String] {
        var read: [String] = []
        for word in words {
            if let digits = word.firstIndex(where: { $0.isASCII && $0.isNumber }),
               let before = numbered[String(word[..<digits])], let number = number(String(word[digits...])) {
                read += [before, String(number)]
            } else if let before = read.last.flatMap({ numbered[$0] }), let number = number(word) {
                read[read.count - 1] = before
                read.append(String(number))
            } else {
                read.append(word)
            }
        }
        return read
    }

    /// The words a number follows to say which of several releases this is, each with its shortest form.
    private static let numbered: [String: String] = [
        "vol": "vol", "volume": "vol", "pt": "pt", "part": "pt", "act": "act", "book": "book", "chapter": "chapter",
        "episode": "episode", "season": "season", "folge": "folge", "parte": "parte", "partie": "partie", "teil": "teil",
        "tome": "tome",
    ]

    private static let romanNumbers = ["i", "ii", "iii", "iv", "v", "vi", "vii", "viii", "ix", "x", "xi", "xii"]
    private static let spelledNumbers = [
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
    ]

    /// The number `word` is: in digits, in Roman ones or spelled out.
    private static func number(_ word: String) -> Int? {
        let listed = romanNumbers.firstIndex(of: word) ?? spelledNumbers.firstIndex(of: word)
        return listed.map { $0 + 1 } ?? Int(word)
    }

    /// `kept`, cut out of `title`, with every number the cut took that says which of several releases it is: "Greatest Hits
    /// (Vol. 2)" is another record than "Greatest Hits" and than "Greatest Hits (Vol. 1)".
    private static func keepingNumbers(_ kept: String, of title: String) -> String {
        let left = numbers(in: kept)
        return ([kept].filter { !$0.isEmpty } + numbers(in: title).filter { !left.contains($0) }).joined(separator: " ")
    }

    /// What says which of several releases `title` is, each as "vol 2".
    private static func numbers(in title: String) -> [String] {
        let words = inDigits(words(of: title))
        return zip(words, words.dropFirst()).filter { numbered[$0] != nil && number($1) != nil }.map { "\($0) \($1)" }
    }

    /// Words that end a title only to name its edition: "Rumours Deluxe Edition".
    private static let editionEndings: Set<String> = [
        "remaster", "remastered", "deluxe", "edition", "expanded", "reissue", "soundtrack", "ost",
    ]

    /// Words that stand before one of those and belong to it.
    private static let editionFillers: Set<String> = [
        "the", "super", "special", "limited", "digital", "legacy", "collectors", "anniversary", "bonus", "track", "version",
        "original", "official", "motion", "picture", "movie", "film", "game", "tv", "series",
    ]

    /// Words that end a title only to say how long the record is: "Bangarang EP".
    private static let formats: Set<String> = ["ep", "single"]

    /// The words of a folded title without the ones at its end that name its format or its edition. One word is always left.
    private static func withoutEdition(_ words: [String]) -> [String] {
        var kept = words
        if kept.count > 1, let last = kept.last, formats.contains(last) { kept.removeLast() }
        guard let last = kept.last, editionEndings.contains(last) else { return kept }
        while kept.count > 1, let last = kept.last,
              editionEndings.contains(last) || editionFillers.contains(last) || isYear(last) || isOrdinal(last) {
            kept.removeLast()
        }
        return kept
    }

    private static func isYear(_ word: String) -> Bool {
        word.utf8.count == 4 && (word.hasPrefix("19") || word.hasPrefix("20")) && word.utf8.allSatisfy(isDigit)
    }

    private static func isOrdinal(_ word: String) -> Bool {
        guard word.utf8.count > 2, ["st", "nd", "rd", "th"].contains(where: word.hasSuffix) else { return false }
        return word.utf8.dropLast(2).allSatisfy(isDigit)
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }

    /// Words that mark a bracket or a subtitle as naming the film or show a soundtrack is from, beside the ones that name an
    /// edition.
    private static let soundtrackWords: Set<String> = ["soundtrack", "soundtracks", "ost", "score", "picture", "inspired", "cast"]

    /// A title without what only says which edition it is: its brackets and subtitle where they name an edition, a
    /// soundtrack or a year, and its guests.
    private static func cleaned(_ title: String) -> String {
        var kept = withoutGroups(LyricsQuery.cleanTitle(title), drops: isDecoration)
        if let (main, rest) = splitOffSubtitle(kept), isDecoration(rest) { kept = main }
        return keys(of: kept).isEmpty ? LyricsText.trim(title) : keepingNumbers(kept, of: title)
    }

    private static func isDecoration(_ text: String) -> Bool {
        namesAnEdition(text) || !soundtrackWords.isDisjoint(with: words(of: text))
    }

    private static func namesAnEdition(_ text: String) -> Bool {
        let words = words(of: text)
        return words.contains(where: LyricsQuery.editionKeywords.contains) || words.allSatisfy { isYear($0) || formats.contains($0) }
    }

    /// `title` without its brackets.
    private static func withoutBrackets(_ title: String) -> String {
        keepingNumbers(withoutGroups(title) { _ in true }, of: title)
    }

    /// `title` without the bracketed parts `drops` names, trimmed. A bracket that never closes runs to the end, which is how
    /// a tag cut short looks.
    private static func withoutGroups(_ title: String, drops: (String) -> Bool) -> String {
        let text = Array(title.unicodeScalars)
        var kept: [Unicode.Scalar] = []
        var at = 0
        while at < text.count {
            guard openings.contains(text[at]) else {
                kept.append(text[at])
                at += 1
                continue
            }
            let group = text[at..<endOfGroup(text, from: at)]
            if !drops(LyricsText.string(group)) { kept += group }
            at = group.endIndex
        }
        return kept.split(whereSeparator: LyricsText.isWhitespace).map { LyricsText.string($0) }.joined(separator: " ")
    }

    private static let openings: Set<Unicode.Scalar> = ["(", "[", "{"]
    private static let closings: Set<Unicode.Scalar> = [")", "]", "}"]

    /// Where the bracket at `start` ends, past its last sign.
    private static func endOfGroup(_ text: [Unicode.Scalar], from start: Int) -> Int {
        var depth = 0
        for at in start..<text.count {
            if openings.contains(text[at]) { depth += 1 }
            if closings.contains(text[at]) { depth -= 1 }
            if depth == 0 { return at + 1 }
        }
        return text.count
    }

    private static let subtitleSeparators = signs([" - ", " \u{2013} ", " \u{2014} ", ": "])

    /// What stands before and after the first sign that sets a subtitle apart.
    private static func splitOffSubtitle(_ title: String) -> (main: String, rest: String)? {
        let text = Array(title.unicodeScalars)
        guard let sign = earliest(of: subtitleSeparators, in: text, from: 0) else { return nil }
        let main = LyricsText.trim(Array(text[..<sign.lowerBound]))
        let rest = LyricsText.trim(Array(text[sign.upperBound...]))
        guard !main.isEmpty, !rest.isEmpty else { return nil }
        return (LyricsText.string(main), LyricsText.string(rest))
    }

    /// The key of a title that begins with its artist's name without it: "Gold" for ABBA's "ABBA Gold". Nil when it does
    /// not, or is nothing else.
    private static func withoutArtist(_ title: String, _ artist: Artist) -> String? {
        let words = words(of: title)
        guard !artist.words.isEmpty, words.count > artist.words.count, words.starts(with: artist.words) else { return nil }
        return runTogether(withoutEdition(Array(words.dropFirst(artist.words.count))))
    }

    /// "Beatles, The" as it is said.
    private static func withArticleFirst(_ name: String) -> String {
        let text = Array(name.unicodeScalars), ending = Array(", the".unicodeScalars)
        guard text.count >= ending.count, text.suffix(ending.count).map(lowercasedASCII) == ending else { return name }
        return "The " + LyricsText.string(text.dropLast(ending.count))
    }

    /// What joins the acts of a joint credit.
    private static let joiners = signs([
        ";", ",", " / ", " \u{00D7} ", " x ", " & ", " + ", " vs. ", " vs ", " with ", " and ",
    ])

    /// Each act a joint credit names, or none for a credit that names one.
    private static func joinedActs(_ name: String) -> [String] {
        let text = Array(name.unicodeScalars)
        let lowered = text.map(lowercasedASCII)
        var acts: [String] = []
        var start = 0
        while let joiner = earliest(of: joiners, in: lowered, from: start) {
            acts.append(LyricsText.trim(LyricsText.string(text[start..<joiner.lowerBound])))
            start = joiner.upperBound
        }
        return acts.isEmpty ? [] : acts + [LyricsText.trim(LyricsText.string(text[start...]))]
    }

    private static func signs(_ signs: [String]) -> [[Unicode.Scalar]] {
        signs.map { Array($0.unicodeScalars) }
    }

    /// Where the first of `signs` stands in `text` at or after `start`, the shortest of several in one place.
    private static func earliest(of signs: [[Unicode.Scalar]], in text: [Unicode.Scalar], from start: Int) -> Range<Int>? {
        for at in start..<max(start, text.count) {
            if let length = signs.filter({ text[at...].starts(with: $0) }).map(\.count).min() { return at..<(at + length) }
        }
        return nil
    }

    private static func lowercasedASCII(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        ("A"..."Z").contains(scalar) ? Unicode.Scalar(UInt8(ascii: scalar) + 0x20) : scalar
    }

    /// The halves of a name written in two scripts, one a script: "BTS" and "방탄소년단" for "BTS (방탄소년단)". None for a name in
    /// one script, or with both in one word, which is how "Official髭男dism" is written.
    private static func partsByScript(_ name: String) -> [String] {
        var parts: [(script: UInt32, words: [String])] = []
        var current: UInt32?
        for word in name.unicodeScalars.split(whereSeparator: { LyricsText.isWhitespace($0) || partBreaks.contains($0) }) {
            let scripts = word.compactMap(script)
            if let first = scripts.first {
                guard scripts.allSatisfy({ $0 == first }) else { return [] }
                current = first
            }
            guard let current else { continue }
            if let known = parts.firstIndex(where: { $0.script == current }) {
                parts[known].words.append(LyricsText.string(word))
            } else {
                parts.append((current, [LyricsText.string(word)]))
            }
        }
        guard parts.count > 1 else { return [] }
        return parts.map { $0.words.joined(separator: " ") }.filter { $0.unicodeScalars.count { script($0) != nil } > 1 }
    }

    private static let partBreaks: Set<Unicode.Scalar> = ["(", ")", "[", "]", "{", "}", "/", "|"]

    /// Which script a letter belongs to, nil for a digit or a sign. Chinese characters and both Japanese syllabaries count as
    /// one, since a name mixes them; scripts without a number of their own are told apart by where they stand in Unicode.
    private static func script(_ scalar: Unicode.Scalar) -> UInt32? {
        guard scalar.properties.isAlphabetic else { return nil }
        return switch scalar.value {
        case 0x0000...0x024F, 0x1E00...0x1EFF, 0x2C60...0x2C7F, 0xA720...0xA7FF, 0xFB00...0xFB06, 0xFF21...0xFF5A: 0
        case 0x0370...0x03FF, 0x1F00...0x1FFF: 1
        case 0x0400...0x052F, 0x2DE0...0x2DFF, 0xA640...0xA69F: 2
        case 0x0600...0x06FF, 0x0750...0x077F, 0x08A0...0x08FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF: 3
        case 0x1100...0x11FF, 0x3130...0x318F, 0xA960...0xA97F, 0xAC00...0xD7FF: 4
        case 0x3005...0x3007, 0x3040...0x30FF, 0x31F0...0x31FF, 0x3400...0x9FFF, 0xF900...0xFAFF, 0xFF66...0xFF9F, 0x20000...0x3FFFF: 5
        default: 0x100 + (scalar.value >> 7)
        }
    }
}
