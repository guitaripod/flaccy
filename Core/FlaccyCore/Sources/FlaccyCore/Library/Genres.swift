import Foundation

/// How the library's Genres page groups albums. A genre is the album genre the
/// album page shows, folded so «Hip-Hop», «hip hop» and «HipHop» are one shelf,
/// split only on the separators tags actually carry (`;`, `,` and NUL, never
/// `/`, which belongs to names like «R&B/Soul»), and cleaned of the
/// non-genre tags crowd-sourced metadata attaches to releases. Untagged albums
/// get no bucket, as in Apple Music. Mirrored in Rust as
/// `linux/shared/src/genres.rs`.
public enum Genres {

    /// One genre and the albums filed under it, as indices into the list handed to `group`.
    public struct Group: Equatable, Sendable {
        public let key: String
        public let name: String
        public let members: [Int]
    }

    /// The albums handed to `group`: the album genre tag and the album's artists.
    public struct Album: Sendable {
        public let tag: String?
        public let artists: [String]

        public init(tag: String?, artists: [String]) {
            self.tag = tag
            self.artists = artists
        }
    }

    /// The identity two genre spellings share: folded like smart-playlist text,
    /// with «&» and the «n» of «Rock 'n' Roll» read as «and», «RnB» as «R&B»,
    /// and everything but letters and digits dropped. The name a genre is shown
    /// by has the key of the genre, so whoever asks for that name finds it.
    public static func key(_ name: String) -> String {
        let words = words(of: SmartText.fold(name))
        return words.enumerated().map { index, word in
            switch word {
            case "n" where index > 0 && index + 1 < words.count: "and"
            case "rnb": "randb"
            default: word
            }
        }.joined()
    }

    /// The runs of letters and digits in `text`, each «&» as a word of its own.
    private static func words(of text: String) -> [String] {
        var words: [String] = []
        var word = String.UnicodeScalarView()
        func endWord() {
            guard !word.isEmpty else { return }
            words.append(String(word))
            word = String.UnicodeScalarView()
        }
        for scalar in text.unicodeScalars {
            if isAlphanumeric(scalar) {
                word.append(scalar)
            } else {
                endWord()
                if scalar == "&" { words.append("and") }
            }
        }
        endWord()
        return words
    }

    /// The genres one album tag names, trimmed, junk dropped, each key once, in tag order.
    public static func names(in tag: String?, artists: [String]) -> [String] {
        guard let tag else { return [] }
        let artistKeys = Set(artists.map(key))
        var seen = Set<String>()
        var out: [String] = []
        for name in pieces(of: tag) {
            let pieceKey = key(name)
            guard isGenre(name, key: pieceKey, artistKeys: artistKeys), seen.insert(pieceKey).inserted else { continue }
            out.append(name)
        }
        return out
    }

    /// The name a genre shows: its most common spelling, ties going to a
    /// spelling with capitals and then to the smallest in byte order; an
    /// all-lowercase name, as Last.fm stores tags, is title-cased.
    public static func displayName(_ spellings: [String]) -> String {
        var counts: [String: Int] = [:]
        for spelling in spellings { counts[spelling, default: 0] += 1 }
        let ranked = counts.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            let lhsCaps = hasCapital(lhs.key), rhsCaps = hasCapital(rhs.key)
            if lhsCaps != rhsCaps { return lhsCaps }
            return Array(lhs.key.utf8).lexicographicallyPrecedes(Array(rhs.key.utf8))
        }
        let best = ranked.first?.key ?? ""
        return hasCapital(best) ? best : titleCased(best)
    }

    /// Every genre in the library with the albums filed under it, ordered by
    /// key and then name so both platforms list them alike; an album with
    /// several genres sits on each shelf.
    public static func group(_ albums: [Album]) -> [Group] {
        var spellings: [String: [String]] = [:]
        var members: [String: [Int]] = [:]
        for (index, album) in albums.enumerated() {
            for name in names(in: album.tag, artists: album.artists) {
                let groupKey = key(name)
                spellings[groupKey, default: []].append(name)
                members[groupKey, default: []].append(index)
            }
        }
        return members.keys
            .map { Group(key: $0, name: displayName(spellings[$0] ?? []), members: members[$0] ?? []) }
            .sorted { lhs, rhs in
                if lhs.key != rhs.key { return Array(lhs.key.utf8).lexicographicallyPrecedes(Array(rhs.key.utf8)) }
                return Array(lhs.name.utf8).lexicographicallyPrecedes(Array(rhs.name.utf8))
            }
    }

    /// Tags that describe the release or the listener rather than its music,
    /// as keys; seen in real Last.fm album tags.
    static let notGenres: Set<String> = [
        "albumsiown", "animatedcoverart", "awesome", "cd", "censoredalbumcover", "checkscans", "datatrack", "deluxe", "deluxeedition",
        "downloadcode", "explicit", "favorite", "favorites", "favourite", "favourites", "hires",
        "isrc", "limitededition", "love", "manoncover", "noisrc", "owned", "remaster", "remastered",
        "seenlive", "titleoncover", "vinyl", "womanoncover",
    ]

    static let acronyms: [String: String] = [
        "dnb": "DnB", "ebm": "EBM", "edm": "EDM", "idm": "IDM", "randb": "R&B", "uk": "UK", "vgm": "VGM",
    ]

    static let minorWords: Set<String> = ["and", "de", "el", "in", "la", "n", "of", "on", "the", "y"]

    /// What stands between a tag's separators, trimmed. Discogs writes one of its genres «Folk, World, & Country», so a later
    /// piece loses the word that joined it to the ones before.
    static func pieces(of tag: String) -> [String] {
        let isSeparator: (Unicode.Scalar) -> Bool = { $0 == ";" || $0 == "," || $0 == "\0" }
        return tag.unicodeScalars.split(omittingEmptySubsequences: false, whereSeparator: isSeparator).enumerated().map { index, piece in
            let piece = SmartText.trimmed(String(piece))
            guard index > 0, let joined = ["& ", "and "].first(where: { piece.unicodeScalars.starts(with: $0.unicodeScalars) })
            else { return piece }
            return SmartText.trimmed(String(piece.unicodeScalars.dropFirst(joined.unicodeScalars.count)))
        }
    }

    private static func isGenre(_ name: String, key: String, artistKeys: Set<String>) -> Bool {
        guard !key.isEmpty, !notGenres.contains(key), !artistKeys.contains(key) else { return false }
        let folded = SmartText.fold(name)
        guard !folded.hasPrefix("private/") else { return false }
        return !key.unicodeScalars.allSatisfy { ("0"..."9").contains($0) } && !startsWithCatalogNumber(folded)
    }

    /// A tag that opens with a run of five or more digits, such as
    /// «40993955 apply ac», is a catalog or barcode number, never a genre.
    private static func startsWithCatalogNumber(_ folded: String) -> Bool {
        let first = folded.split(separator: " ", maxSplits: 1).first ?? ""
        return first.unicodeScalars.count >= 5 && first.unicodeScalars.allSatisfy { ("0"..."9").contains($0) }
    }

    private static func isAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.isAlphabetic { return true }
        switch scalar.properties.generalCategory {
        case .decimalNumber, .letterNumber, .otherNumber: return true
        default: return false
        }
    }

    private static func hasCapital(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.properties.isUppercase }
    }

    /// Title case word by word, words split on spaces and hyphens: acronyms in
    /// capitals, short joining words lowercase unless they open the name.
    private static func titleCased(_ text: String) -> String {
        var out = ""
        var word = ""
        var isFirst = true
        func flush() {
            guard !word.isEmpty else { return }
            out += casedWord(word, isFirst: isFirst)
            isFirst = false
            word = ""
        }
        for character in text {
            if character == " " || character == "-" {
                flush()
                out.append(character)
            } else {
                word.append(character)
            }
        }
        flush()
        return out
    }

    private static func casedWord(_ word: String, isFirst: Bool) -> String {
        let wordKey = key(word)
        if let acronym = acronyms[wordKey] { return acronym }
        if !isFirst, minorWords.contains(wordKey) { return word }
        guard let first = word.unicodeScalars.first else { return word }
        return String(first).uppercased() + String(String.UnicodeScalarView(word.unicodeScalars.dropFirst()))
    }
}
