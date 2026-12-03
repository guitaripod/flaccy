import Foundation
import Synchronization

/// The disc or side a release title names, and the number it takes in play
/// order: "Score (Disc 2)" is number 2, "Score [Side B]" is number 2.
public struct DiscMarker: Sendable, Equatable {

    public let number: Int
    public let label: String

    public init(number: Int, label: String) {
        self.number = number
        self.label = label
    }
}

/// Shared library-hygiene primitives: edition-aware title/artist normalization,
/// duplicate-track grouping, and album-variation consolidation. This is the
/// single source of truth reused by wantlist ownership matching and the desktop
/// "Clean Up Library" feature; the Linux app mirrors this exact spec in
/// `linux/src/hygiene.rs`, so any change here must be reflected there.
public enum LibraryHygiene {

    public static let wantlistKeywords: Set<String> = [
        "deluxe", "edition", "remaster", "bonus", "expanded", "anniversary",
        "special", "extended", "complete", "reissue", "version", "collector",
        "platinum", "legacy", "super", "tour", "feat", "ft.", "with", "explicit",
        "clean", "mono", "stereo", "single", "ep",
    ]

    /// The consolidation set intentionally drops `single`, `ep`, `with`, `feat`,
    /// `ft.` and `version` so a standalone single or an acoustic/live version is
    /// never silently folded into the album; `bonus` still catches "Bonus Track
    /// Version". It adds past-tense/plural edition forms the exact-word matcher
    /// would otherwise miss ("Remastered", "Remixes") since those are among the
    /// most common variation suffixes.
    public static let consolidationKeywords: Set<String> =
        wantlistKeywords
        .subtracting(["single", "ep", "with", "feat", "ft.", "version"])
        .union(["remastered", "remasters", "remix", "remixed", "remixes", "reissued"])

    /// The album title with its disc marker removed, so every disc of one
    /// release shares a title: "Score (Disc 2)", "Score - CD 2", "Score Disc 2"
    /// and "Score [Side A]" all read "Score", and so does "Score (Disc 2)
    /// [SHM-CD, UICR-1094]" — everything after the marker is release decoration.
    /// A title carrying no marker comes back unchanged, which is what keeps
    /// "Greatest Hits Vol. 1" and "Vol. 2" apart — a volume is a release of its
    /// own, a disc is part of one.
    ///
    /// Mirrored in Rust as `keys::release_title`; both halves are pinned by the
    /// same cases.
    public static func releaseTitle(_ raw: String) -> String {
        if let known = releaseTitles.withLock({ $0[raw] }) { return known }
        let stripped = strippingDiscMarker(from: raw)
        releaseTitles.withLock { known in
            if known.count >= primaryArtistMemoLimit { known.removeAll(keepingCapacity: true) }
            known[raw] = stripped
        }
        return stripped
    }

    private static let releaseTitles = Mutex<[String: String]>([:])

    private static func strippingDiscMarker(from raw: String) -> String {
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return raw }
        var cuts = bracketedDiscCuts(in: title)
        if let separated = separatedDiscStart(in: title) { cuts.append(separated) }
        if let trailing = trailingWordDiscStart(in: title) { cuts.append(trailing) }
        for cut in cuts.sorted() {
            let stripped = trimmingReleaseTail(String(title[..<cut]))
            if !stripped.isEmpty { return stripped }
        }
        return raw
    }

    private static func bracketedDiscCuts(in title: String) -> [String.Index] {
        let brackets: [(open: Character, close: Character)] = [("(", ")"), ("[", "]"), ("{", "}")]
        var cuts: [String.Index] = []
        var index = title.startIndex
        while index < title.endIndex {
            guard let bracket = brackets.first(where: { $0.open == title[index] }) else {
                index = title.index(after: index)
                continue
            }
            let innerStart = title.index(after: index)
            guard let close = title[innerStart...].firstIndex(of: bracket.close) else { break }
            if isDiscMarker(String(title[innerStart..<close])) { cuts.append(index) }
            index = title.index(after: close)
        }
        return cuts
    }

    private static func separatedDiscStart(in title: String) -> String.Index? {
        var start: String.Index?
        for separator in [" - ", " – ", " — ", ": "] {
            guard let range = title.range(of: separator, options: .backwards) else { continue }
            guard isDiscMarker(String(title[range.upperBound...])) else { continue }
            start = start.map { max($0, range.lowerBound) } ?? range.lowerBound
        }
        return start
    }

    private static func trailingWordDiscStart(in title: String) -> String.Index? {
        var searchEnd = title.endIndex
        for _ in 0..<2 {
            guard let space = title[..<searchEnd].lastIndex(where: { $0.isWhitespace }) else { return nil }
            if isDiscMarker(String(title[title.index(after: space)...])) { return space }
            searchEnd = space
        }
        return nil
    }

    /// The disc or side a release title names, when it names one. Reads the
    /// same markers `releaseTitle` drops: a bracketed or suffix "Disc 2",
    /// "CD 2", "Disk 2", "Disc 1 of 4", "Side B" or a joined "CD2".
    public static func discMarker(inAlbumTitle raw: String) -> DiscMarker? {
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        var candidates: [(index: String.Index, segment: String)] = []
        for cut in bracketedDiscCuts(in: title) {
            let open = title[cut]
            let close: Character = open == "(" ? ")" : (open == "[" ? "]" : "}")
            let innerStart = title.index(after: cut)
            guard let closeIndex = title[innerStart...].firstIndex(of: close) else { continue }
            candidates.append((cut, String(title[innerStart..<closeIndex])))
        }
        if let separated = separatedDiscStart(in: title) {
            candidates.append((separated, String(title[separated...])))
        }
        if let trailing = trailingWordDiscStart(in: title) {
            candidates.append((trailing, String(title[trailing...])))
        }
        return candidates
            .sorted { $0.index < $1.index }
            .lazy
            .compactMap { discMarker(inSegment: $0.segment) }
            .first
    }

    private static func discMarker(inSegment segment: String) -> DiscMarker? {
        let words = segment.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        guard let first = words.first else { return nil }
        if words.count == 1, let number = joinedDiscNumber(first) {
            return DiscMarker(number: number, label: "Disc \(number)")
        }
        if first == "side", words.count == 2, let number = sideNumber(words[1]) {
            return DiscMarker(number: number, label: "Side \(words[1].uppercased())")
        }
        guard isDiscWord(first) else { return nil }
        if words.count == 2, let number = discNumberValue(words[1]) {
            return DiscMarker(number: number, label: "Disc \(number)")
        }
        if words.count == 4, words[2] == "of",
           let number = discNumberValue(words[1]), discNumberValue(words[3]) != nil {
            return DiscMarker(number: number, label: "Disc \(number)")
        }
        return nil
    }

    private static func discNumberValue(_ word: String) -> Int? {
        if let value = Int(word), (1...99).contains(value), word.allSatisfy(\.isNumber) { return value }
        return spelledDiscNumberValues[word]
    }

    private static func joinedDiscNumber(_ word: String) -> Int? {
        for prefix in ["disc", "disk", "cd"] where word.hasPrefix(prefix) {
            let number = String(word.dropFirst(prefix.count))
            if !number.isEmpty, number.allSatisfy(\.isNumber), let value = Int(number), (1...99).contains(value) {
                return value
            }
        }
        return nil
    }

    private static func sideNumber(_ word: String) -> Int? {
        guard word.utf8.count == 1, let scalar = word.unicodeScalars.first,
              (0x61...0x7A).contains(scalar.value) else { return nil }
        return Int(scalar.value - 0x61) + 1
    }

    private static func trimmingReleaseTail(_ value: String) -> String {
        var end = value.endIndex
        trimming: while end > value.startIndex {
            let character = value[value.index(before: end)]
            switch character {
            case " ", "\t", "-", "–", "—", ":", ",": end = value.index(before: end)
            default: break trimming
            }
        }
        return String(value[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isDiscMarker(_ segment: String) -> Bool {
        let words = segment.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        guard !words.isEmpty else { return false }
        if words.count == 1 { return isJoinedDiscWord(words[0]) }
        if words[0] == "side" { return words.count == 2 && isSideLetter(words[1]) }
        guard isDiscWord(words[0]) else { return false }
        if words.count == 2 { return isDiscNumber(words[1]) }
        return words.count == 4 && isDiscNumber(words[1]) && words[2] == "of" && isDiscNumber(words[3])
    }

    private static func isDiscWord(_ word: String) -> Bool {
        word == "disc" || word == "disk" || word == "cd"
    }

    private static func isSideLetter(_ word: String) -> Bool {
        word.utf8.count == 1 && word.utf8.allSatisfy { (0x61...0x7A).contains($0) }
    }

    private static func isDiscNumber(_ word: String) -> Bool {
        if let value = Int(word), (1...99).contains(value), word.allSatisfy(\.isNumber) { return true }
        return spelledDiscNumbers.contains(word)
    }

    private static let spelledDiscNumbers: Set<String> = [
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
    ]

    private static let spelledDiscNumberValues: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
        "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12,
    ]

    private static func isJoinedDiscWord(_ word: String) -> Bool {
        for prefix in ["disc", "disk", "cd"] where word.hasPrefix(prefix) {
            let number = String(word.dropFirst(prefix.count))
            if !number.isEmpty, number.allSatisfy(\.isNumber), let value = Int(number), (1...99).contains(value) {
                return true
            }
        }
        return false
    }

    /// The lead artist of a possibly-collaborative credit: the portion before
    /// the first multi-artist separator, with any trailing "feat."/"featuring"
    /// clause stripped. Only splits on separators that unambiguously join
    /// artists (";", "/", "×") so single names containing "&" or "," ("Corvid &
    /// Crane", "Earth, Wind & Fire") are preserved.
    public static func primaryArtist(_ raw: String) -> String {
        if let known = primaryArtists.withLock({ $0[raw] }) { return known }
        let primary = splitPrimaryArtist(raw)
        primaryArtists.withLock { known in
            if known.count >= primaryArtistMemoLimit { known.removeAll(keepingCapacity: true) }
            known[raw] = primary
        }
        return primary
    }

    /// The same credit is asked about once per song and once per play — a library of twelve
    /// thousand songs and a history of a hundred and sixty thousand plays name a few thousand
    /// artists — and each answer is seventeen case-insensitive searches, which was most of the
    /// CPU an iPad spent settling album credits and building Recap at launch. The answer never
    /// changes for a credit, so it is kept, up to a bound.
    private static let primaryArtists = Mutex<[String: String]>([:])
    private static let primaryArtistMemoLimit = 50_000

    private static let artistSeparators = [";", " / ", " × ", " x ", " & ", " + ", " vs. ", " vs ", " feat. ", " feat ",
                                           " ft. ", " ft ", " featuring ", " (feat.", " (ft.", " (featuring", " with "]

    private static let asciiArtistSeparators: [[UInt8]] = artistSeparators
        .filter { $0.utf8.allSatisfy { $0 < 0x80 } }
        .map { Array($0.utf8) }

    private static func splitPrimaryArtist(_ raw: String) -> String {
        if let ascii = splitPrimaryArtistASCII(raw) { return ascii }
        var name = raw
        for separator in artistSeparators {
            if let range = name.range(of: separator, options: [.caseInsensitive]) {
                name = String(name[..<range.lowerBound])
            }
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? raw : trimmed
    }

    /// The full split's answer for a plain ASCII credit: each separator is looked for in a lowercased copy, which for
    /// ASCII is exactly what the case-insensitive search matches, and the credit is cut at the same byte. Nil for a
    /// credit with any other character, which takes the full path.
    private static func splitPrimaryArtistASCII(_ raw: String) -> String? {
        var bytes = Array(raw.utf8)
        guard bytes.allSatisfy({ $0 < 0x80 }) else { return nil }
        var lowered = bytes.map { (0x41...0x5A).contains($0) ? $0 + 0x20 : $0 }
        for separator in asciiArtistSeparators {
            guard let cut = firstOffset(of: separator, in: lowered) else { continue }
            bytes.removeSubrange(cut...)
            lowered.removeSubrange(cut...)
        }
        let trimmed = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? raw : trimmed
    }

    private static func firstOffset(of needle: [UInt8], in haystack: [UInt8]) -> Int? {
        guard !needle.isEmpty, haystack.count >= needle.count else { return nil }
        let first = needle[0]
        for start in 0...(haystack.count - needle.count) where haystack[start] == first {
            var matches = true
            for offset in 1..<needle.count where haystack[start + offset] != needle[offset] {
                matches = false
                break
            }
            if matches { return start }
        }
        return nil
    }

    /// Aggressive artist grouping key: the lead artist, diacritic-folded and
    /// stripped of case, whitespace and punctuation, so "deadmau5"/"Deadmau5",
    /// "Beyoncé"/"Beyonce", "Jay-Z"/"Jay Z" and "deadmau5 & Kaskade" all collapse
    /// to one artist.
    public static func artistKey(_ credit: String) -> String {
        normalize(primaryArtist(credit))
    }

    public static func normalize(_ value: String) -> String {
        if let ascii = asciiAlphanumericFold(value) { return ascii }
        let folded = value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        var result = String.UnicodeScalarView()
        for scalar in folded.unicodeScalars where CharacterSet.alphanumerics.contains(scalar) {
            result.append(scalar)
        }
        return String(result)
    }

    public static func baseTitle(_ raw: String, keywords: Set<String> = wantlistKeywords) -> String {
        let lowered = raw.lowercased()
        guard mayCarryEdition(lowered) else { return normalize(lowered) }
        var title = stripDecoratedBrackets(from: lowered, keywords: keywords)
        for separator in [" - ", ": ", " – "] {
            if let range = title.range(of: separator),
               containsEditionKeyword(String(title[range.upperBound...]), keywords: keywords) {
                title = String(title[..<range.lowerBound])
            }
        }
        return normalize(title)
    }

    /// The full fold's answer for plain ASCII text, the common case for tags, without Foundation's Unicode folding:
    /// letters lowercased, digits kept, everything else dropped. Nil for text with any other character.
    private static func asciiAlphanumericFold(_ value: String) -> String? {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(value.utf8.count)
        for byte in value.utf8 {
            switch byte {
            case 0x30...0x39, 0x61...0x7A: bytes.append(byte)
            case 0x41...0x5A: bytes.append(byte + 0x20)
            case 0x80...: return nil
            default: continue
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Whether a title holds a bracket or a byte that starts one of the separators an edition suffix follows
    /// (" - ", ": ", " – "). Most titles hold none, and for those every bracket and separator search comes back empty.
    private static func mayCarryEdition(_ title: String) -> Bool {
        title.utf8.contains { byte in
            byte == UInt8(ascii: "(") || byte == UInt8(ascii: "[") || byte == UInt8(ascii: "{")
                || byte == UInt8(ascii: "-") || byte == UInt8(ascii: ":") || byte == 0xE2
        }
    }

    /// An album's title is folded once per song on it by every duplicate pass, so the answer is kept per title, up to a
    /// bound, as `primaryArtist` keeps credits.
    public static func consolidationBaseTitle(_ raw: String) -> String {
        if let known = consolidationBaseTitles.withLock({ $0[raw] }) { return known }
        let base = baseTitle(raw, keywords: consolidationKeywords)
        consolidationBaseTitles.withLock { known in
            if known.count >= primaryArtistMemoLimit { known.removeAll(keepingCapacity: true) }
            known[raw] = base
        }
        return base
    }

    private static let consolidationBaseTitles = Mutex<[String: String]>([:])

    public static func matchKey(title: String, artist: String, keywords: Set<String> = wantlistKeywords) -> String {
        normalize(artist) + "\u{0}" + baseTitle(title, keywords: keywords)
    }

    /// Album identity for edition folding: lead artist only (feat./with stripped)
    /// so a track tagged "50 Cent Feat. Eminem" still sits on the 50 Cent album.
    public static func consolidationKey(title: String, artist: String) -> String {
        artistKey(artist) + "\u{0}" + consolidationBaseTitle(title)
    }

    private static func stripDecoratedBrackets(from value: String, keywords: Set<String>) -> String {
        var result = value
        for (open, close) in [("(", ")"), ("[", "]"), ("{", "}")] {
            var searchStart = result.startIndex
            while let openRange = result.range(of: open, range: searchStart..<result.endIndex),
                  let closeRange = result.range(of: close, range: openRange.upperBound..<result.endIndex) {
                let segment = String(result[openRange.upperBound..<closeRange.lowerBound])
                if containsEditionKeyword(segment, keywords: keywords) {
                    result.removeSubrange(openRange.lowerBound..<closeRange.upperBound)
                    searchStart = result.startIndex
                } else {
                    searchStart = closeRange.upperBound
                }
            }
        }
        return result
    }

    private static func containsEditionKeyword(_ segment: String, keywords: Set<String>) -> Bool {
        let words = segment.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        return words.contains { keywords.contains($0) }
            || (keywords.contains("ft.") && segment.lowercased().contains("ft."))
    }

    public static func isLossless(_ codec: String?) -> Bool {
        guard let codec else { return false }
        return ["FLAC", "ALAC", "WAV", "AIFF", "AIF"].contains(codec.uppercased())
    }

    public struct AlbumVariant: Sendable, Hashable {
        public let title: String
        public let artist: String

        public init(title: String, artist: String) {
            self.title = title
            self.artist = artist
        }
    }
}
