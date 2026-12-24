import Foundation

/// What a page calls the disc, or the side of a record, that its songs are on. The library sorts and groups by English
/// names ("Disc 2", "Side A"), so they are put into the reader's language only here.
nonisolated enum DiscCopy {

    static func name(_ label: String) -> String {
        let words = label.split(separator: " ", maxSplits: 1).map(String.init)
        guard words.count == 2 else { return label }
        if words[0] == "Disc", let number = Int(words[1]) { return String(localized: "Disc \(number)") }
        if words[0] == "Side" { return String(localized: "Side \(words[1])") }
        return label
    }
}
