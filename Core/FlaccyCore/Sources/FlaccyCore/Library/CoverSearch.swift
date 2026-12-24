import Foundation

/// How a cover is looked for online: what the catalogs are asked, which of their answers are shown and in what order.
///
/// Nothing here reaches the network. Mirrored in Rust as `linux/library/src/cover_search.rs`; both halves are pinned by
/// the same cases.
public enum CoverSearch {

    public static let confidentScore = 0.5
    public static let confidentMinimum = 3
    /// Below it neither the title nor the artist is the one looked for, and a catalog has only guessed.
    public static let plausibleScore = 0.25
    public static let resultCap = 24

    /// Words that name an edition and never a record of its own. "Version" alone is not one: "1989 (Taylor's Version)" has
    /// a cover of its own, while "2011 Remastered Version" and "Bonus Track Version" say so with another word.
    private static let editionWords: Set<String> = [
        "deluxe", "edition", "remaster", "remastered", "remasters", "bonus", "expanded", "anniversary", "reissue",
        "reissued", "collector", "collectors", "explicit", "mono", "stereo",
    ]

    /// The title as a catalog is asked for it, in the case it was written: without its disc and without what only names
    /// its edition. A catalog asked for "The Dark Side of the Moon [2011 Remastered Version]" word by word answers with
    /// other records that were remastered. A title that is nothing else stays whole.
    public static func catalogTitle(_ title: String) -> String {
        let release = LibraryHygiene.releaseTitle(title)
        var kept = withoutEditionBrackets(release)
        for separator in [" - ", " \u{2013} ", ": "] {
            guard let sign = kept.range(of: separator, options: .backwards) else { continue }
            if namesAnEdition(kept[sign.upperBound...]) { kept = String(kept[..<sign.lowerBound]) }
        }
        kept = kept.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return LibraryHygiene.albumTitleKey(kept).isEmpty ? release : kept
    }

    private static func withoutEditionBrackets(_ title: String) -> String {
        var kept = ""
        var rest = Substring(title)
        while let open = rest.firstIndex(where: { "([{".contains($0) }) {
            let closing: Character = rest[open] == "(" ? ")" : rest[open] == "[" ? "]" : "}"
            guard let close = rest[open...].firstIndex(of: closing) else { break }
            let after = rest.index(after: close)
            kept += rest[..<open]
            if !namesAnEdition(rest[open..<after]) { kept += rest[open..<after] }
            rest = rest[after...]
        }
        return kept + rest
    }

    private static func namesAnEdition(_ text: Substring) -> Bool {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.contains { editionWords.contains(String($0)) }
    }

    /// One picture a catalog offers: which catalog it is and which place that gave it, and what it is a cover of.
    public struct Answer: Sendable {
        public let catalog: Int
        public let place: Int
        public let title: String
        public let artist: String
        public let score: Double

        public init(catalog: Int, place: Int, title: String, artist: String, score: Double) {
            self.catalog = catalog
            self.place = place
            self.title = title
            self.artist = artist
            self.score = score
        }
    }

    /// Which of `answers` are shown, best first, as their positions.
    ///
    /// For the search the album itself makes (`words` nil) the closest title and artist lead, and weak answers are left
    /// out once there are enough good ones, or while a catalog is still to answer, so none is shown only to go again. One
    /// that shares neither the title nor the artist is never shown. For
    /// words a person typed, the answers that hold all of them lead and the catalogs take turns, each in its own order, so
    /// one that answers a lot does not push the others off the end.
    public static func shown(_ answers: [Answer], words: String?, everyCatalogAnswered: Bool) -> [Int] {
        guard let words else { return closest(answers, everyCatalogAnswered: everyCatalogAnswered) }
        let query = LibrarySearch.Query(words)
        let order = answers.indices.map { index in
            let answer = answers[index]
            return (query.matches(fields: [answer.title, answer.artist]) ? 0 : 1, answer.place, answer.catalog, index)
        }
        return order.sorted(by: <).prefix(resultCap).map(\.3)
    }

    private static func closest(_ answers: [Answer], everyCatalogAnswered: Bool) -> [Int] {
        let ranked = answers.indices.filter { answers[$0].score >= plausibleScore }.sorted { left, right in
            let (left, right) = (answers[left], answers[right])
            if left.score != right.score { return left.score > right.score }
            return (left.catalog, left.place) < (right.catalog, right.place)
        }
        let confident = ranked.filter { answers[$0].score >= confidentScore }
        let isEnough = confident.count >= confidentMinimum || !everyCatalogAnswered
        return Array((isEnough ? confident : ranked).prefix(resultCap))
    }

    /// The order for a shelf that already shows `settled`: those stay where they are and the rest of `ranked` follows, so
    /// a catalog that answers late never moves a cover from under a finger.
    public static func keeping(_ settled: [String], before ranked: [String]) -> [String] {
        let kept = Set(settled)
        return settled + ranked.filter { !kept.contains($0) }
    }

    /// The pictures worth a place on the shelf, in the order of `ranked`: those that have arrived, each picture once. The
    /// editions of an album and the catalogs that carry it mostly share one cover. `chosen` keeps its place, whatever it
    /// looks like.
    public static func shelf(ranked: [String], pictures: [String: CoverFingerprint], chosen: String?) -> [String] {
        let chosenPicture = chosen.flatMap { pictures[$0] }
        var shown: [CoverFingerprint] = []
        return ranked.filter { id in
            guard let picture = pictures[id] else { return false }
            guard id != chosen else { return true }
            if chosenPicture?.isSamePicture(as: picture) == true || shown.contains(where: picture.isSamePicture) { return false }
            shown.append(picture)
            return true
        }
    }
}

/// What a cover looks like, small enough to tell whether two files hold the same picture: its colours on a coarse grid.
public struct CoverFingerprint: Sendable, Equatable {

    /// The grid is this many places wide and high.
    public static let side = 16

    /// How far the colour of one place may lie, over red, green and blue together, between two copies of one picture.
    /// Among the covers twelve searches found, copies from Apple Music and Deezer lie 40 apart at most and the closest two
    /// different ones 58; The White Album with its name printed and with it embossed lie 60 apart.
    private static let tolerance = 48

    private let colours: [UInt8]

    /// `rgb` is the picture scaled to `side` by `side`, three bytes a pixel, row by row from the top. Nil for any other
    /// amount.
    public init?(rgb: [UInt8]) {
        guard rgb.count == Self.side * Self.side * 3 else { return nil }
        colours = rgb
    }

    /// One place that differs is enough to tell two covers apart, so a small sticker counts and the noise a file's
    /// compression leaves on a plain ground does not.
    public func isSamePicture(as other: CoverFingerprint) -> Bool {
        stride(from: 0, to: colours.count, by: 3).allSatisfy { place in
            (place..<place + 3).reduce(0) { $0 + abs(Int(colours[$1]) - Int(other.colours[$1])) } <= Self.tolerance
        }
    }
}
