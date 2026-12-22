import Foundation

/// How a typed query finds an album, an artist, a song or a playlist, the same
/// on every client. Text is folded before it is compared: case and accents go,
/// and punctuation is read both as a word break and as nothing at all, so
/// "ac dc", "acdc" and "AC/DC" all meet. A query is cut into words and every
/// word must be found somewhere in the row, in any order and in any field, so
/// "beatles abbey" finds Abbey Road.
///
/// Names hold signs that nobody types. "And", in the listener's own language,
/// finds "&", "+" and "'n'", so "simon and garfunkel" and "guns and roses" find
/// both acts. A sign that stands for a letter is read as that letter as well,
/// so "asap rocky" finds A$AP Rocky. A sign typed beside words rules no row
/// out; typed alone it finds the names that hold it, so "÷" finds "÷ (Deluxe)".
///
/// `rank` says how well a name answers the query, which is the order results
/// are shown in. Folded text is UTF-8 and is compared byte by byte, so a Thai
/// letter finds a name before its vowel is typed. Mirrored in Rust as
/// `linux/shared/src/library_search.rs`.
public enum LibrarySearch {

    typealias Bytes = [UInt8]

    /// Keeps the fields of one haystack, and the readings of one field, apart.
    /// A query word can never contain it, so a match can never straddle two.
    static let fieldBreak = UInt8(ascii: "\n")
    static let space = UInt8(ascii: " ")

    /// How well a name answers a query, best first.
    public enum Rank: Int, Comparable, Sendable {
        /// The name is the query.
        case exact
        /// The name begins with the query as typed.
        case prefix
        /// Every word of the query begins a word of the name.
        case wordPrefix
        /// Every word of the query is somewhere in the name.
        case contains
        /// The name alone does not answer it; the row's other fields do.
        case elsewhere

        public static func < (lhs: Rank, rhs: Rank) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    /// What a query is matched against for one row: every field folded and
    /// kept apart. Build it once per row and keep it when the rows outlive a
    /// keystroke.
    public static func haystack(_ fields: [String]) -> String {
        String(decoding: folded(fields), as: UTF8.self)
    }

    /// Every field in every way it can be read, or the signs themselves for a
    /// name made of nothing else ("÷", "!!!"), which would otherwise fold away.
    private static func folded(_ fields: [String]) -> Bytes {
        var out = Bytes()
        var folded = Folded()
        for (index, field) in fields.enumerated() {
            if index > 0 { out.append(fieldBreak) }
            folded.fill(field.unicodeScalars)
            if folded.isEmpty {
                append(signs: field.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars, to: &out)
            } else {
                folded.append(to: &out)
            }
        }
        return out
    }

    /// The rows `rank` gives a rank, the best answers first and equally good
    /// ones in the order they came.
    public static func bestFirst<Row>(_ rows: [Row], rank: (Row) -> Rank?) -> [Row] {
        rows.enumerated()
            .compactMap { index, row in rank(row).map { (rank: $0, index: index, row: row) } }
            .sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }
            .map(\.row)
    }

    /// A typed query, cut into folded words.
    public struct Query: Sendable, Equatable {

        private let words: [Word]

        public init(_ text: String) {
            let typed = text.unicodeScalars.split(whereSeparator: \.properties.isWhitespace)
            var folded = Folded()
            let words = typed.enumerated().map { index, word in
                Word(word, at: index, of: typed.count, folding: &folded)
            }
            self.words = words.contains(where: \.isRequired) ? words : words.map(\.typedAlone)
        }

        /// A query of nothing but spaces asks for nothing and matches every row.
        public var isEmpty: Bool { words.isEmpty }

        /// Whether every word of the query is in a haystack built by
        /// `LibrarySearch.haystack`.
        public func matches(haystack: String) -> Bool {
            haystack.utf8.withContiguousStorageIfAvailable(matches) ?? Bytes(haystack.utf8).withUnsafeBufferPointer(matches)
        }

        /// Whether every word of the query is in one of `fields`.
        public func matches(fields: [String]) -> Bool {
            isEmpty || LibrarySearch.folded(fields).withUnsafeBufferPointer(matches)
        }

        private func matches(_ haystack: UnsafeBufferPointer<UInt8>) -> Bool {
            words.allSatisfy { !$0.isRequired || $0.isIn(haystack) }
        }

        /// How well a row named `name` answers the query, or nil when the name
        /// and the row's `other` fields together do not hold every word of it.
        /// The name is judged by the whole query and by the words the other
        /// fields do not answer (the title in "metallica one"), and the better
        /// of the two counts, so the song called One comes before a song that
        /// merely mentions both words in its title.
        public func rank(name: String, other: [String] = []) -> Rank? {
            guard !isEmpty else { return nil }
            let nameText = LibrarySearch.folded([name])
            let otherText = LibrarySearch.folded(other)
            let left = otherText.withUnsafeBufferPointer { text in words.filter { !$0.isIn(text) } }
            let byAll = Self.rank(of: words, in: nameText)
            guard left.count < words.count else { return byAll }
            return [byAll, Self.rank(of: left, in: nameText)].compactMap(\.self).min()
        }

        /// How well a name answers `words`, or nil when it lacks one it must
        /// hold. A sign it does not hold says nothing about it.
        private static func rank(of words: [Word], in nameText: Bytes) -> Rank? {
            let held = nameText.withUnsafeBufferPointer { text in words.filter { $0.isIn(text) } }
            guard held.count == words.count || !words.contains(where: { $0.isRequired && !held.contains($0) }) else { return nil }
            guard !held.isEmpty else { return .elsewhere }
            var names = nameText.split(separator: LibrarySearch.fieldBreak, omittingEmptySubsequences: false)
            if nameText.withUnsafeBufferPointer(LibrarySearch.holdsAnd) {
                names += names.map(LibrarySearch.withoutAnds)
            }
            let phrases = Self.phrases(of: held)
            let runTogether = held.flatMap { $0.reading(0) }
            if names.contains(where: { name in name.elementsEqual(runTogether) || phrases.contains { name.elementsEqual($0) } }) {
                return .exact
            }
            if names.contains(where: { name in phrases.contains { name.starts(with: $0) } }) { return .prefix }
            let everyWordBeginsOne = nameText.withUnsafeBufferPointer { text in held.allSatisfy { $0.beginsAWord(in: text) } }
            return everyWordBeginsOne ? .wordPrefix : .contains
        }

        /// `words` as one phrase: once for each way they can be read, and once
        /// more without the "and"s among them.
        private static func phrases(of words: [Word]) -> [Bytes] {
            let ways = 0..<(words.map(\.readings.count).max() ?? 0)
            func phrases(_ words: [Word]) -> [Bytes] {
                ways.map { way in Bytes(words.map { $0.reading(way) }.joined(separator: [LibrarySearch.space])) }
            }
            let withoutAnds = words.filter { !$0.isAnd }
            guard withoutAnds.count < words.count, !withoutAnds.isEmpty else { return phrases(words) }
            return phrases(words) + phrases(withoutAnds)
        }
    }

    /// One word of a typed query.
    private struct Word: Sendable, Equatable {

        /// Every way it can be read, the one without its punctuation first.
        let readings: [Bytes]
        /// Whether it may stand for the "and" a name writes in its own way.
        let isAnd: Bool
        /// Whether a row that does not hold it is ruled out. A sign typed
        /// beside words rules nothing out, for names are written with it and
        /// without.
        let isRequired: Bool

        /// A sign when the query is made of nothing else: it is what is asked
        /// for, and stands for itself.
        var typedAlone: Word { Word(readings: readings, isAnd: false, isRequired: true) }

        private init(readings: [Bytes], isAnd: Bool, isRequired: Bool) {
            self.readings = readings
            self.isAnd = isAnd
            self.isRequired = isRequired
        }

        /// The word at `index` of a query of `count` words. The first is never
        /// an "and", and a single letter is one only between two words: the
        /// "y" that ends "simon y" may be the start of the next.
        init(_ text: Substring.UnicodeScalarView, at index: Int, of count: Int, folding folded: inout Folded) {
            folded.fill(text)
            if folded.isEmpty {
                var signs = Bytes()
                LibrarySearch.append(signs: text, to: &signs)
                self.init(readings: [signs], isAnd: index > 0 && LibrarySearch.writtenAnds.contains(signs), isRequired: false)
                return
            }
            let joined = String(decoding: folded.joined, as: UTF8.self)
            self.init(
                readings: folded.wordReadings,
                isAnd: index > 0 && LibrarySearch.andWords.contains(joined)
                    && (index + 1 < count || joined.unicodeScalars.count > 1),
                isRequired: true
            )
        }

        func isIn(_ haystack: UnsafeBufferPointer<UInt8>) -> Bool {
            readings.contains { LibrarySearch.position(of: $0, in: haystack) != nil }
                || (isAnd && LibrarySearch.holdsAnd(haystack))
        }

        func beginsAWord(in haystack: UnsafeBufferPointer<UInt8>) -> Bool {
            readings.contains { LibrarySearch.begins($0, aWordIn: haystack) }
                || (isAnd && LibrarySearch.holdsAnd(haystack))
        }

        /// The word read the `way`-th way, or without its punctuation when it
        /// has fewer.
        func reading(_ way: Int) -> Bytes {
            way < readings.count ? readings[way] : readings[0]
        }
    }

    /// One name or one typed word in every way it can be read. Each reading is
    /// lowercase and unaccented and holds single spaces between words with none
    /// at either end.
    private struct Folded {

        /// Punctuation read as a word break: "ac dc".
        private(set) var spaced = Bytes()
        /// Punctuation read as nothing: "acdc".
        private(set) var joined = Bytes()
        /// Signs that stand for a letter read as that letter: "asap rocky" for
        /// "A$AP Rocky". Empty when there is none.
        private(set) var lettered = Bytes()
        /// Words made only of signs kept in their place: "simon & garfunkel".
        /// Empty when there is none, or nothing else.
        private(set) var signed = Bytes()

        /// Whether the text held no letter and no digit.
        var isEmpty: Bool { spaced.isEmpty }

        /// Every way a typed word can be read, the one without its punctuation
        /// first.
        var wordReadings: [Bytes] {
            [joined] + (spaced == joined ? [] : [spaced]) + (lettered.isEmpty ? [] : [lettered])
        }

        /// Every reading that says something the ones before it do not.
        func append(to out: inout Bytes) {
            out += spaced
            if joined != spaced { out.append(LibrarySearch.fieldBreak); out += joined }
            if !lettered.isEmpty { out.append(LibrarySearch.fieldBreak); out += lettered }
            if !signed.isEmpty { out.append(LibrarySearch.fieldBreak); out += signed }
        }

        mutating func fill<Text: Collection>(_ text: Text) where Text.Element == Unicode.Scalar {
            spaced.removeAll(keepingCapacity: true)
            joined.removeAll(keepingCapacity: true)
            lettered.removeAll(keepingCapacity: true)
            signed.removeAll(keepingCapacity: true)
            var (wordHasLetters, wordHasSigns) = (false, false)
            var (holdsSignWords, mayHoldLetterSigns) = (false, false)
            for scalar in text {
                let scalar = LibrarySearch.halfWidth(scalar)
                let start = joined.count
                switch LibrarySearch.fold(scalar, into: &joined) {
                case .letter:
                    spaced += joined[start...]
                    wordHasLetters = true
                case .mark:
                    break
                case .sign:
                    LibrarySearch.breakWord(&spaced)
                    wordHasSigns = true
                    if scalar == "&" || scalar == "+" { holdsSignWords = true }
                    if scalar == "$" || scalar == "!" || scalar == "×" { mayHoldLetterSigns = true }
                case .space:
                    LibrarySearch.breakWord(&spaced)
                    LibrarySearch.breakWord(&joined)
                    if wordHasSigns, !wordHasLetters { holdsSignWords = true }
                    (wordHasLetters, wordHasSigns) = (false, false)
                }
            }
            if wordHasSigns, !wordHasLetters { holdsSignWords = true }
            LibrarySearch.endWord(&spaced)
            LibrarySearch.endWord(&joined)
            guard !spaced.isEmpty else { return }
            if mayHoldLetterSigns { fillLettered(text.map(LibrarySearch.halfWidth)) }
            if holdsSignWords { fillSigned(text) }
        }

        /// "$" is an s and "×" an x wherever they stand, and "!" is an i
        /// between two letters: A$AP Rocky, SPY×FAMILY and P!nk, but not Help!
        private mutating func fillLettered(_ text: [Unicode.Scalar]) {
            var afterLetter = false
            for (index, scalar) in text.enumerated() {
                let beforeLetter = index + 1 < text.count && LibrarySearch.isAlphanumeric(text[index + 1])
                let read: Unicode.Scalar = switch scalar {
                case "$": "s"
                case "×": "x"
                case "!" where afterLetter && beforeLetter: "i"
                default: scalar
                }
                let kind = LibrarySearch.fold(read, into: &lettered)
                if kind == .space { LibrarySearch.breakWord(&lettered) }
                afterLetter = kind == .letter
            }
            LibrarySearch.endWord(&lettered)
            if lettered == joined { lettered.removeAll(keepingCapacity: true) }
        }

        /// Keeps the words made only of signs, and gives "&" and "+" a place of
        /// their own even where a name writes them against its words.
        private mutating func fillSigned<Text: Collection>(_ text: Text) where Text.Element == Unicode.Scalar {
            for word in text.split(whereSeparator: \.properties.isWhitespace) {
                LibrarySearch.breakWord(&signed)
                let start = signed.count
                var hasLetters = false
                for scalar in word {
                    let scalar = LibrarySearch.halfWidth(scalar)
                    switch LibrarySearch.fold(scalar, into: &signed) {
                    case .letter:
                        hasLetters = true
                    case .sign:
                        LibrarySearch.breakWord(&signed)
                        if scalar == "&" || scalar == "+" { signed += [UInt8(truncatingIfNeeded: scalar.value), LibrarySearch.space] }
                    case .mark, .space:
                        break
                    }
                }
                if !hasLetters {
                    signed.removeSubrange(start...)
                    LibrarySearch.append(signs: word, to: &signed)
                }
            }
            LibrarySearch.endWord(&signed)
        }
    }

    /// What a character is to the word it stands in.
    private enum Kind {
        case letter
        case mark
        case sign
        case space
    }

    /// Appends the folded letters of `scalar` to `text` and says what it is.
    private static func fold(_ scalar: Unicode.Scalar, into text: inout Bytes) -> Kind {
        if scalar.isASCII { return foldASCII(UInt8(truncatingIfNeeded: scalar.value), into: &text) }
        if scalar.properties.isWhitespace { return .space }
        if isMark(scalar) { return .mark }
        var kind = Kind.sign
        for lower in scalar.properties.lowercaseMapping.unicodeScalars {
            if let letters = foldedLetters[lower] {
                text += letters
                kind = .letter
            } else if isMark(lower) {
                kind = .letter
            } else if isAlphanumeric(lower) {
                text += UTF8.encode(lower).unsafelyUnwrapped
                kind = .letter
            }
        }
        return kind
    }

    private static func foldASCII(_ byte: UInt8, into text: inout Bytes) -> Kind {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "a")...UInt8(ascii: "z"):
            text.append(byte)
            return .letter
        case UInt8(ascii: "A")...UInt8(ascii: "Z"):
            text.append(byte + 0x20)
            return .letter
        case 0x09, 0x0A, 0x0C, 0x0D, 0x20:
            return .space
        default:
            return .sign
        }
    }

    private static func breakWord(_ text: inout Bytes) {
        if let last = text.last, last != space { text.append(space) }
    }

    private static func endWord(_ text: inout Bytes) {
        if text.last == space { text.removeLast() }
    }

    /// Appends a text made only of signs as it is compared: "÷", "&", "!!!".
    private static func append(signs: some Sequence<Unicode.Scalar>, to out: inout Bytes) {
        for sign in signs {
            out += halfWidth(sign).properties.lowercaseMapping.utf8
        }
    }

    /// The plain form of a full-width letter, digit or sign, which is how
    /// Japanese tags may write a Latin name.
    private static func halfWidth(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        guard (0xFF01...0xFF5E).contains(scalar.value) else { return scalar }
        return Unicode.Scalar(scalar.value - 0xFEE0) ?? scalar
    }

    /// A mark that belongs to the letter before it: an accent, an Arabic
    /// vowel, or the stroke that stretches an Arabic word.
    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0300...0x036F, 0x0640, 0x064B...0x065F, 0x0670: true
        default: false
        }
    }

    private static func isAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.isAlphabetic { return true }
        switch scalar.properties.generalCategory {
        case .decimalNumber, .letterNumber, .otherNumber: return true
        default: return false
        }
    }

    private static func position(of word: Bytes, in text: UnsafeBufferPointer<UInt8>) -> Int? {
        guard let start = text.baseAddress, !word.isEmpty, let found = memmem(start, text.count, word, word.count) else { return nil }
        return UnsafeRawPointer(start).distance(to: found)
    }

    private static func begins(_ word: Bytes, aWordIn text: UnsafeBufferPointer<UInt8>) -> Bool {
        var from = 0
        while let found = position(of: word, in: UnsafeBufferPointer(rebasing: text[from...])) {
            let start = from + found
            if start == 0 || text[start - 1] == space || text[start - 1] == fieldBreak { return true }
            from = start + 1
        }
        return false
    }

    /// The words for "and", folded, in the languages Flaccy speaks that write
    /// it apart from its neighbours, and the "n" of rock 'n' roll.
    private static let andWords: Set<String> = [
        "and", "n", "und", "et", "y", "e", "ed", "og", "och", "en", "ja", "dan", "i", "и", "ve", "va", "و",
    ]

    /// How a name writes "and", each as a word of its own.
    private static let writtenAnds: [Bytes] = ["&", "+", "n", "and"].map { Bytes($0.utf8) }
    private static let writtenAndsBetweenWords: [Bytes] = writtenAnds.map { [space] + $0 + [space] }

    /// Whether some name in `haystack` joins two words with an "and" of its own.
    private static func holdsAnd(_ haystack: UnsafeBufferPointer<UInt8>) -> Bool {
        writtenAndsBetweenWords.contains { position(of: $0, in: haystack) != nil }
    }

    /// A folded name without the "and"s that join its words: "guns roses". One
    /// that begins or ends it joins nothing and stays.
    private static func withoutAnds(_ name: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
        let words = name.split(separator: space, omittingEmptySubsequences: false)
        let kept = words.enumerated().filter { index, word in
            index == 0 || index == words.count - 1 || !writtenAnds.contains { word.elementsEqual($0) }
        }
        return ArraySlice(kept.map(\.element).joined(separator: [space]))
    }

    /// What each letter with a mark, each ligature and each variant of a letter
    /// is read as, lowercase only. Letters outside it are compared as written.
    private static let foldedLetters: [Unicode.Scalar: Bytes] = {
        let groups: [(String, String)] = [
            ("1", "¹"),
            ("2", "²"),
            ("3", "³"),
            ("a", "àáâãäåāăąǎǟǡǻȁȃȧḁạảấầẩẫậắằẳẵặª"),
            ("b", "ḃḅḇ"),
            ("c", "çćĉċčḉ"),
            ("d", "ďḋḍḏḑḓđð"),
            ("e", "èéêëēĕėęěȅȇȩḕḗḙḛḝẹẻẽếềểễệ"),
            ("f", "ḟ"),
            ("g", "ĝğġģǧǵḡ"),
            ("h", "ĥȟḣḥḧḩḫẖħ"),
            ("i", "ìíîïĩīĭįǐȉȋḭḯỉịı"),
            ("j", "ĵǰ"),
            ("k", "ķǩḱḳḵ"),
            ("l", "ĺļľḷḹḻḽł"),
            ("m", "ḿṁṃ"),
            ("n", "ñńņňǹṅṇṉṋŋ"),
            ("o", "òóôõöōŏőơǒǫǭȍȏȫȭȯȱṍṏṑṓọỏốồổỗộớờởỡợøǿº"),
            ("p", "ṕṗ"),
            ("r", "ŕŗřȑȓṙṛṝṟ"),
            ("s", "śŝşšșṡṣṥṧṩ"),
            ("t", "ţťțṫṭṯṱẗŧ"),
            ("u", "ùúûüũūŭůűųưǔǖǘǚǜȕȗṳṵṷṹṻụủứừửữự"),
            ("v", "ṽṿ"),
            ("w", "ŵẁẃẅẇẉẘ"),
            ("x", "ẋẍ"),
            ("y", "ýÿŷȳẏẙỳỵỷỹ"),
            ("z", "źżžẑẓẕ"),
            ("α", "άἀἁἂἃἄἅἆἇὰάᾀᾁᾂᾃᾄᾅᾆᾇᾰᾱᾲᾳᾴᾶᾷ"),
            ("ε", "έἐἑἒἓἔἕὲέ"),
            ("η", "ήἠἡἢἣἤἥἦἧὴήᾐᾑᾒᾓᾔᾕᾖᾗῂῃῄῆῇ"),
            ("ι", "ΐίϊἰἱἲἳἴἵἶἷὶίῐῑῒΐῖῗ"),
            ("ο", "όὀὁὂὃὄὅὸό"),
            ("ρ", "ῤῥ"),
            ("σ", "ς"),
            ("υ", "ΰϋύὐὑὒὓὔὕὖὗὺύῠῡῢΰῦῧ"),
            ("ω", "ώὠὡὢὣὤὥὦὧὼώᾠᾡᾢᾣᾤᾥᾦᾧῲῳῴῶῷ"),
            ("а", "ӑӓ"),
            ("г", "ѓ"),
            ("е", "ѐёӗ"),
            ("ж", "ӂӝ"),
            ("з", "ӟ"),
            ("и", "йѝӣӥ"),
            ("к", "ќ"),
            ("о", "ӧ"),
            ("у", "ўӯӱӳ"),
            ("ч", "ӵ"),
            ("ы", "ӹ"),
            ("э", "ӭ"),
            ("і", "ї"),
            ("ѵ", "ѷ"),
            ("ә", "ӛ"),
            ("ө", "ӫ"),
            ("ا", "أإآٱ"),
            ("ه", "ة"),
            ("و", "ؤ"),
            ("ي", "ىئ"),
            ("ae", "æǣǽ"),
            ("ij", "ĳ"),
            ("no", "№"),
            ("oe", "œ"),
            ("ss", "ß"),
            ("th", "þ"),
        ]
        var table = [Unicode.Scalar: Bytes]()
        for (folded, letters) in groups {
            for letter in letters.unicodeScalars {
                table[letter] = Bytes(folded.utf8)
            }
        }
        return table
    }()
}
