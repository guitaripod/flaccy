import Foundation

/// Which end a line of the app's own language begins at.
public enum ReadingOrder {

    /// Whether the language the app speaks is written from right to left, such as Arabic.
    public static let startsAtTheRight = Bundle.main.preferredLocalizations.first.map {
        Locale.Language(identifier: $0).characterDirection == .rightToLeft
    } ?? false
}

/// What stands between two facts. The space before the dot is one no line may break at, so a line of facts that wraps
/// ends with the dot and never begins with one.
private let dotBetweenFacts = "\u{00A0}\u{00B7} "

extension String {

    /// A sentence that brings its own dots, such as "Library built Dec 24 · 125 tracks", with each of them kept beside the
    /// words before it, and every number beside what it counts.
    public var dotsKept: String {
        replacing("  \u{00B7}", with: "\u{00A0}\u{00A0}\u{00B7}").replacing(" \u{00B7}", with: "\u{00A0}\u{00B7}").numbersKept
    }

    /// The words with every number kept beside the one after it, so that no line ends in "9" and the next begins with
    /// "hours of music".
    var numbersKept: String {
        guard contains(" ") else { return self }
        var kept = ""
        kept.reserveCapacity(utf8.count)
        var before: Character?
        var rest = self[...]
        while let character = rest.popFirst() {
            let joins = character == " " && before?.isWholeNumber == true && rest.first?.isLetter == true
            kept.append(joins ? "\u{00A0}" : character)
            before = character
        }
        return kept
    }
}

extension Sequence<String> {

    /// Several facts on one line with a middle dot between them, such as "FLAC · 24 bit · 1,411 kbps". A fact may bring
    /// a dot of its own, as "FLAC · 24/48" does.
    ///
    /// Plainly joined, a line that begins with a Latin word is laid out from the left even in Arabic, and the Arabic
    /// facts in it change places. Read from the right, the line therefore says where it begins, and every fact keeps to
    /// itself.
    public func joinedByDots(fromTheRight: Bool = ReadingOrder.startsAtTheRight) -> String {
        guard fromTheRight else { return map(\.dotsKept).joined(separator: dotBetweenFacts) }
        return "\u{200F}" + map { "\u{2068}\($0.dotsKept)\u{2069}" }.joined(separator: dotBetweenFacts)
    }
}
