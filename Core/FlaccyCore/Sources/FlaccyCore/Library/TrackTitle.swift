import Foundation

/// The title a person should see for a song whose tag carries its track number in front of it. Mirrored in Rust as
/// `keys::without_track_number` and `keys::display_title` in `linux/library/src/keys.rs`; the vectors in
/// `TrackTitleTests` are the Rust tests' own.
public enum TrackTitle {

    /// A title tagged with its track number in front of it ("03 - Heartless", "01. Dark Fantasy", "(07) Song",
    /// "A2 - Song") without the number. A number that is the title or starts it without a separator ("99 Problems",
    /// "1979", "7 Rings") stays, and so does any title that would be left without a letter.
    public static func withoutTrackNumber(_ title: String) -> String {
        strippedPrefix(title) ?? title
    }

    /// The title to store and show: the track number taken off when it is a tag prefix, and whitespace runs folded to
    /// one space. A prefix followed only by a space is removed only when it is the row's own zero-padded track number,
    /// so "99 Problems" and "7 Rings" survive while "01 Rise of the Speedmen" on track 1 loses its number.
    public static func display(_ raw: String, trackNumber: Int) -> String {
        let candidate = strippedPrefix(raw) ?? (trackNumber > 0 ? strippedNumberSpace(raw, trackNumber: trackNumber) : nil) ?? raw
        let collapsed = candidate.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return collapsed.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : collapsed
    }

    /// The title after a separated track-number prefix, or nil when the title carries none.
    private static func strippedPrefix(_ title: String) -> String? {
        let trimmed = title.drop(while: \.isWhitespace)
        let bracketed = trimmed.first == "(" || trimmed.first == "["
        var body = bracketed ? trimmed.dropFirst() : trimmed
        if let side = body.first, "ABCDabcd".contains(side), body.dropFirst().first.map(isASCIIDigit) == true {
            body = body.dropFirst()
        }
        let digits = body.prefix(while: isASCIIDigit).count
        guard (1...3).contains(digits) else { return nil }
        let afterNumber = body.dropFirst(digits)
        let rest: Substring?
        if bracketed {
            rest = afterNumber.first.map { ")]".contains($0) } == true ? afterNumber.dropFirst() : nil
        } else {
            let spaced = afterNumber.drop(while: \.isWhitespace)
            rest = spaced.first.map { "-.\u{2013}\u{2014}_)".contains($0) } == true ? spaced.dropFirst() : nil
        }
        guard let remainder = rest?.drop(while: \.isWhitespace), remainder.contains(where: \.isLetter) else { return nil }
        return String(remainder)
    }

    /// The title after a zero-padded track number and whitespace, when that number is the row's own and below ten.
    private static func strippedNumberSpace(_ raw: String, trackNumber: Int) -> String? {
        let trimmed = raw.drop(while: \.isWhitespace)
        let expected = trackNumber < 10 ? "0\(trackNumber)" : String(trackNumber)
        guard expected.hasPrefix("0"), trimmed.hasPrefix(expected) else { return nil }
        let after = trimmed.dropFirst(expected.count)
        guard after.first?.isWhitespace == true else { return nil }
        let rest = after.drop(while: \.isWhitespace)
        return rest.contains(where: \.isLetter) ? String(rest) : nil
    }

    private static func isASCIIDigit(_ character: Character) -> Bool {
        character.isASCII && character.isNumber
    }
}
