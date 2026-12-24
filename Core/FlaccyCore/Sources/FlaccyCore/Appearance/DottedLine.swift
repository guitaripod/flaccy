import Foundation

/// Which end a line of the app's own language begins at.
public enum ReadingOrder {

    /// Whether the language the app speaks is written from right to left, such as Arabic.
    public static let startsAtTheRight = Bundle.main.preferredLocalizations.first.map {
        Locale.Language(identifier: $0).characterDirection == .rightToLeft
    } ?? false
}

extension Sequence<String> {

    /// Several facts on one line with a middle dot between them, such as "FLAC · 24 bit · 1,411 kbps".
    ///
    /// Plainly joined, a line that begins with a Latin word is laid out from the left even in Arabic, and the Arabic
    /// facts in it change places. Read from the right, the line therefore says where it begins, and every fact keeps to
    /// itself.
    public func joinedByDots(fromTheRight: Bool = ReadingOrder.startsAtTheRight) -> String {
        guard fromTheRight else { return joined(separator: " \u{00B7} ") }
        return "\u{200F}" + map { "\u{2068}\($0)\u{2069}" }.joined(separator: " \u{00B7} ")
    }
}
