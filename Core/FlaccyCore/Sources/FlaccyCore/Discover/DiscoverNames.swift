import Foundation

extension Discover {

    /// What an album's title is compared by.
    public struct Title: Sendable, Hashable {
        /// The same for every edition of it and every way to write it.
        public var base: String
        /// The same only for what the library itself takes for one title. Of two albums with one base it tells which is
        /// meant: "Grateful Dead" and "The Grateful Dead" are two records.
        public var exact: String

        public init(base: String, exact: String) {
            self.base = base
            self.exact = exact
        }
    }

    /// How Discover tells that a name in the library and one in its catalogue mean the same artist or album.
    ///
    /// The library's own keys decide what is grouped on a page, so they keep apart what only might be one. Here an album
    /// must not look missing because its files say "and" for "&", "Vol. One" for "Volume 1" or "20th Anniversary Edition"
    /// without brackets: the base of a title leaves out what people write in more than one way, and the library's key
    /// beside it tells apart the few albums this runs together.
    ///
    /// Mirrored in Rust as `linux/library/src/discover/names.rs`; both halves are pinned by the same cases.
    enum Names {

        /// Words people put into a name and leave out of it.
        private static let small: Set<String> = ["the", "and"]
        /// What an edition is called by a word of its own at the end of a title.
        private static let editions: Set<String> = ["deluxe", "edition", "reissue", "remaster", "remastered"]
        /// Words that belong to such a word when they stand right before it.
        private static let beforeAnEdition: Set<String> = [
            "bonus", "collector", "collectors", "expanded", "extended", "legacy", "limited", "platinum", "special", "super", "track",
        ]
        /// Words that only say which edition right before the word "edition" itself.
        private static let beforeTheWord: Set<String> = [
            "anniversary", "diamond", "digital", "european", "gold", "international", "japan", "japanese", "standard", "tour", "uk", "us",
        ]
        /// Where in the world a pressing is from, alone in brackets.
        private static let places: Set<String> = ["australia", "eu", "europe", "germany", "import", "japan", "japanese", "uk", "us", "usa", "u.s."]
        /// What begins the part of a title that says it is a film's or a game's music.
        private static let soundtrack: [[String]] = [
            ["original", "motion", "picture"], ["original", "soundtrack"], ["original", "score"], ["original", "music"], ["original", "game"],
            ["original", "video", "game"], ["original", "movie"], ["original", "film"], ["original", "series"], ["original", "television"],
            ["original", "tv"], ["original", "cast"], ["original", "broadway"], ["original", "london"], ["motion", "picture"], ["music", "from"],
            ["music", "inspired"], ["soundtrack"], ["ost"], ["o", "s", "t"],
        ]
        private static let numbers: [String: String] = {
            let names = [["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"], ["i", "ii", "iii", "iv", "v", "vi", "vii", "viii", "ix", "x"]]
            return Dictionary(uniqueKeysWithValues: names.flatMap { names in names.enumerated().map { ($1, String($0 + 1)) } })
        }()

        /// What an artist's whole name is compared by; a name of signs alone ("!!!") by the signs.
        static func artist(_ name: String) -> String {
            let words = withoutSmall(words(inPlainLetters(name)))
            return words.isEmpty ? "\u{1}" + name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : words.joined()
        }

        /// What a title of the library's is compared by.
        static func title(_ title: String) -> Title {
            Title(base: base(title), exact: LibraryHygiene.consolidationBaseTitle(title))
        }

        /// The library's key of a title in the catalogue, whose titles would push its own out of the store it keeps them in.
        static func exact(_ title: String) -> String {
            LibraryHygiene.albumBaseTitle(title, keywords: LibraryHygiene.consolidationKeywords)
        }

        static func base(_ title: String) -> String {
            let text = LibraryHygiene.withoutEdition(withoutPressing(inPlainLetters(title)), keywords: LibraryHygiene.consolidationKeywords)
            var words = withoutSmall(words(withoutYearInFront(text)))
            words.removeLast(words.count - beforeTheEdition(words))
            words.removeLast(words.count - beforeTheSoundtrack(words))
            words.removeLast(words.count - beforeTheEP(words))
            numberTheVolumes(&words)
            return words.isEmpty ? exact(title) : words.joined()
        }

        /// `name` in small letters, its apostrophes gone and the signs that stand for a letter as that letter: "Ke$ha",
        /// "P!nk", "4×4=12".
        private static func inPlainLetters(_ name: String) -> String {
            let lowered = name.lowercased()
            guard lowered.utf8.contains(where: { $0 == UInt8(ascii: "!") || $0 == UInt8(ascii: "$") || $0 == UInt8(ascii: "'") || $0 >= 0x80 }) else { return lowered }
            let letters = Array(lowered.unicodeScalars)
            var plain = String.UnicodeScalarView()
            for (at, letter) in letters.enumerated() {
                switch letter {
                case "'", "\u{2018}", "\u{2019}", "\u{2bc}": continue
                case "$": plain.append("s")
                case "\u{d7}": plain.append("x")
                case "!" where at > 0 && at + 1 < letters.count && letters[at - 1].properties.isAlphabetic && letters[at + 1].properties.isAlphabetic: plain.append("i")
                default: plain.append(letter)
                }
            }
            return String(plain)
        }

        /// The words of a text already in small letters, by their letters and digits.
        private static func words(_ text: String) -> [String] {
            if text.utf8.allSatisfy({ $0 < 0x80 }) {
                return text.utf8.split { !isLetterOrDigit($0) }.map { String(Substring($0)) }
            }
            return text.unicodeScalars.split { !$0.properties.isAlphabetic && $0.properties.numericType == nil }
                .map { LibraryHygiene.normalize(String($0)) }
                .filter { !$0.isEmpty }
        }

        private static func isLetterOrDigit(_ byte: UInt8) -> Bool {
            (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte) || isDigit(byte)
        }

        private static func isDigit(_ byte: UInt8) -> Bool {
            (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
        }

        /// `words` without the small ones, or all of them when they are all small.
        private static func withoutSmall(_ words: [String]) -> [String] {
            let kept = words.filter { !small.contains($0) }
            return kept.isEmpty ? words : kept
        }

        /// "1994 - Southernplayalisticadillacmuzik" without the year somebody sorts their folders by.
        private static func withoutYearInFront(_ title: String) -> String {
            guard title.utf8.contains(UInt8(ascii: "-")), let dash = title.firstRange(of: " - ") else { return title }
            let (year, rest) = (title[..<dash.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines), title[dash.upperBound...])
            return isYear(year) && !rest.allSatisfy(\.isWhitespace) ? String(rest) : title
        }

        /// `title` without the brackets that hold only where a pressing is from or which year's mix it has.
        private static func withoutPressing(_ title: String) -> String {
            var out = String.UnicodeScalarView()
            var rest = title.unicodeScalars[...]
            while let open = rest.firstIndex(where: { $0 == "(" || $0 == "[" }) {
                let inside = rest[rest.index(after: open)...]
                guard let close = inside.firstIndex(where: { $0 == ")" || $0 == "]" }) else { break }
                out += rest[..<open]
                if !saysOnlyThePressing(String(inside[..<close])) { out += rest[open...close] }
                rest = rest[rest.index(after: close)...]
            }
            return out.isEmpty && rest.startIndex == title.startIndex ? title : String(out + rest)
        }

        private static func saysOnlyThePressing(_ inside: String) -> Bool {
            let said = inside.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !places.contains(said) else { return true }
            guard said.hasSuffix(" mix") else { return false }
            let year = said.dropLast(" mix".count)
            return isYear(year.hasSuffix(" stereo") ? year.dropLast(" stereo".count) : year)
        }

        /// How many of `words` stand before those that end a title by saying which edition it is, as "20th Anniversary
        /// Edition" and "2011 Remaster" do. One is always left.
        private static func beforeTheEdition(_ words: [String]) -> Int {
            var kept = words.count
            var after = ""
            while kept > 1, saysEdition(words[kept - 1], after: words[kept - 2], before: after) {
                after = words[kept - 1]
                kept -= 1
            }
            return kept
        }

        /// Whether a word belongs to an edition's name, by the words on its two sides; `next` is empty at the end of a title
        /// and else a word that does.
        private static func saysEdition(_ word: String, after last: String, before next: String) -> Bool {
            if editions.contains(word) { return true }
            if word == "version" { return beforeAnEdition.contains(last) || editions.contains(last) }
            if word == "anniversary", isOrdinal(last) { return true }
            if isOrdinal(word) { return next == "anniversary" }
            if isYear(word) { return editions.contains(next) || next.isEmpty && editions.contains(last) }
            return !next.isEmpty && beforeAnEdition.contains(word) || (next == "edition" || next == "version") && beforeTheWord.contains(word)
        }

        /// How many of `words` stand before "Original Motion Picture Soundtrack" and whatever else says so; all of them where
        /// it begins the title.
        private static func beforeTheSoundtrack(_ words: [String]) -> Int {
            words.indices.dropFirst().first { at in soundtrack.contains { words[at...].starts(with: $0) } } ?? words.count
        }

        /// How many of `words` stand before the "EP" or "E.P." stores put at the end.
        private static func beforeTheEP(_ words: [String]) -> Int {
            if words.count > 1, words.last == "ep" { return words.count - 1 }
            if words.count > 2, words.suffix(2) == ["e", "p"] { return words.count - 2 }
            return words.count
        }

        /// Writes "Volume One", "Vol. I" and "Vol. 1" alike, and the parts of a work.
        private static func numberTheVolumes(_ words: inout [String]) {
            for at in words.indices {
                switch words[at] {
                case "volume", "vol": words[at] = "vol"
                case "part", "pt": words[at] = "pt"
                default: continue
                }
                if at + 1 < words.count, let number = numbers[words[at + 1]] { words[at + 1] = number }
            }
        }

        private static func isYear(_ word: some StringProtocol) -> Bool {
            word.utf8.count == 4 && (word.hasPrefix("19") || word.hasPrefix("20")) && word.utf8.allSatisfy(isDigit)
        }

        private static func isOrdinal(_ word: String) -> Bool {
            word.utf8.count > 2 && ["st", "nd", "rd", "th"].contains(word.suffix(2)) && word.utf8.dropLast(2).allSatisfy(isDigit)
        }
    }
}
