import Foundation

/// The alphabetical order of library lists in the reader's own language, as a key worked out once
/// per name, so sorting fifty thousand songs stays a plain string comparison instead of fifty
/// thousand locale-aware ones.
///
/// An accent folds onto its base letter, so German files "Über den Wolken" among the U's and
/// "Straße" beside "Strasse". A letter the language keeps apart from its base keeps its own place:
/// Swedish and Finnish put Å, Ä and Ö after Z, Danish and Norwegian Æ, Ø and Å, Spanish Ñ after N.
/// Which letters those are is asked of the locale's own collation once, at creation.
public struct LibraryCollation: Sendable {
    public static let current = LibraryCollation(locale: .current)

    private let separateKeys: [Character: String]
    private let separateLetters: [Character: String]

    public init(locale: Locale) {
        var keys = Self.aliases(in: locale)
        var letters: [Character: String] = [:]
        var markerIndex: UInt32 = 0
        var group: (letter: Character, key: String)?
        for entry in Self.separateLetters(in: locale) {
            if let current = group, Self.filedTogether(entry.letter, current.letter, in: locale) {
                keys[entry.letter] = current.key
                continue
            }
            let marker = Character(Unicode.Scalar(Self.firstMarker + markerIndex)!)
            markerIndex += 1
            let key = String(entry.predecessor) + String(marker)
            keys[entry.letter] = key
            letters[marker] = String(entry.letter).uppercased()
            group = (entry.letter, key)
        }
        separateKeys = keys
        separateLetters = letters
    }

    /// The key a name sorts by: compare two keys with `<`.
    public func key(_ value: String) -> String {
        if value.utf8.allSatisfy({ $0 < 0x80 }) { return value.lowercased() }
        var result = ""
        result.reserveCapacity(value.utf8.count)
        for character in value.precomposedStringWithCanonicalMapping.lowercased() {
            if character.isASCII {
                result.append(character)
            } else if let separate = separateKeys[character] {
                result += separate
            } else if !character.isLetter && !character.isNumber {
                result.append(Self.symbolMarker)
                result.append(character)
            } else {
                result += Self.folded(character)
            }
        }
        return result
    }

    /// The letter a name is filed under in a list's index: its folded first letter, the letter
    /// itself where the language keeps it apart, or "#" for a name that starts with no letter.
    public func indexLetter(of value: String) -> String {
        guard let first = value.first else { return "#" }
        let folded = key(String(first))
        if let marker = folded.dropFirst().first, let letter = separateLetters[marker] { return letter }
        guard let letter = folded.first, letter.isLetter else { return "#" }
        return String(letter).uppercased()
    }

    /// Two names in this order, for a short list sorted pair by pair.
    public func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = key(lhs)
        let right = key(rhs)
        return left == right ? .orderedSame : (left < right ? .orderedAscending : .orderedDescending)
    }

    /// The elements in the order of their fields' keys, each field compared only when the ones
    /// before it tie, with every key worked out once.
    public func sorted<Element>(_ elements: [Element], by fields: (Element) -> [String]) -> [Element] {
        elements
            .map { element in (keys: fields(element).map(key), element: element) }
            .sorted { $0.keys.lexicographicallyPrecedes($1.keys) }
            .map(\.element)
    }

    private static let firstMarker: UInt32 = 0xF0000

    /// Put before a symbol or emoji outside ASCII, so a name that starts with one files with the
    /// names that start with a digit or punctuation, under "#" at the top, as ASCII symbols do.
    private static let symbolMarker: Character = "\u{01}"

    private static let candidates: [Character] = Array("åäöøæüõœšžčřěůďťňłñçğşıőűśźżćńąęđ")

    private static let alphabet: [Character] = Array("abcdefghijklmnopqrstuvwxyz")

    private static let expansions: [Character: String] = [
        "ß": "ss", "æ": "ae", "œ": "oe", "ø": "o", "ł": "l", "đ": "d", "ð": "d", "þ": "th", "ı": "i", "ŋ": "n",
    ]

    /// One lowercase letter with its accent folded off. Only Latin letters fold, so Cyrillic,
    /// Greek and every other script keeps the letters its own alphabet orders.
    private static func folded(_ character: Character) -> String {
        if let expansion = expansions[character] { return expansion }
        guard let scalar = character.unicodeScalars.first, isLatin(scalar) else { return String(character) }
        return String(character).folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    private static func isLatin(_ scalar: Unicode.Scalar) -> Bool {
        (0x00C0...0x024F).contains(scalar.value) || (0x1E00...0x1EFF).contains(scalar.value)
    }

    private static func baseLetter(of letter: Character) -> Character {
        Character(String(folded(letter).prefix(1)))
    }

    private static func ordered(_ lhs: String, _ rhs: String, in locale: Locale) -> ComparisonResult {
        lhs.compare(rhs, options: [.caseInsensitive], range: nil, locale: locale)
    }

    /// Whether this locale files two letters as one, telling them apart only when everything after
    /// them is equal: German files Ä with A, Swedish Ü with Y and Ø with Ö.
    private static func filedTogether(_ letter: Character, _ other: Character, in locale: Locale) -> Bool {
        ordered("\(letter)a", "\(other)b", in: locale) == .orderedAscending
            && ordered("\(letter)b", "\(other)a", in: locale) == .orderedDescending
    }

    /// The plain letter this locale files an accented letter as.
    private static func plainEquivalent(of letter: Character, in locale: Locale) -> Character? {
        alphabet.first { filedTogether(letter, $0, in: locale) }
    }

    private static func aliases(in locale: Locale) -> [Character: String] {
        var aliases: [Character: String] = [:]
        for letter in candidates {
            guard let plain = plainEquivalent(of: letter, in: locale), plain != baseLetter(of: letter) else { continue }
            aliases[letter] = String(plain)
        }
        return aliases
    }

    /// The accented letters this locale's collation keeps apart from every plain letter, each with
    /// the plain letter it follows, in the order the locale puts them.
    private static func separateLetters(in locale: Locale) -> [(letter: Character, predecessor: Character)] {
        func ordered(_ lhs: String, _ rhs: String) -> ComparisonResult {
            Self.ordered(lhs, rhs, in: locale)
        }
        let separate = candidates.compactMap { letter -> (letter: Character, predecessor: Character)? in
            let base = baseLetter(of: letter)
            guard base.isASCII, plainEquivalent(of: letter, in: locale) == nil,
                  ordered("\(letter)a", "\(base)z") == .orderedDescending else { return nil }
            let next = alphabet.firstIndex { ordered(String(letter), String($0)) == .orderedAscending }
            let predecessor = next.map { $0 > 0 ? alphabet[$0 - 1] : alphabet[0] } ?? "z"
            return (letter, predecessor)
        }
        return separate.sorted { ordered(String($0.letter), String($1.letter)) == .orderedAscending }
    }
}
