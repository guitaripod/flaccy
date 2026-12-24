import Foundation

/// Reads what a person types into one of the equalizer's fields, in the digits, the decimal sign and the units of any
/// language: a field shows "٢٫٥ kHz" in Arabic, and a change to that text has to count.
public enum EqualizerEntry {

    /// The first number in `text`, so "+3,5 dB" is 3.5 and "\u{2212}2.4" is -2.4. Nil when there is none.
    public static func number(_ text: String) -> Double? {
        read(text)?.value
    }

    /// `text` in hertz: "90", "90 Hz", "2.5k" and "2,5 kHz". A sign before exactly three digits groups thousands, as in
    /// "1,250" and "12.500 Hz", since nobody types a frequency to the thousandth of a hertz. Nil when it holds no number.
    public static func frequency(_ text: String) -> Double? {
        guard let entry = read(text) else { return nil }
        let isKilohertz = ["k", "\u{043A}", "\u{0643}"].contains { entry.unit.hasPrefix($0) }
        return isKilohertz || entry.decimals == 3 ? entry.value * 1_000 : entry.value
    }

    /// The first number in a text, how many digits follow its decimal sign, and what stands after it.
    private static func read(_ text: String) -> (value: Double, decimals: Int, unit: String)? {
        let characters = Array(text.lowercased().filter { !isMark($0) })
        guard let first = characters.firstIndex(where: { digit($0) != nil }) else { return nil }
        var start = first
        var digits = ""
        if start > 0, isDecimalSign(characters[start - 1]) {
            digits = "0."
            start -= 1
        }
        var end = first
        while end < characters.count {
            let goesOn = end + 1 < characters.count && digit(characters[end + 1]) != nil
            if let digit = digit(characters[end]) {
                digits.append(digit)
            } else if goesOn, isDecimalSign(characters[end]), !digits.contains(".") {
                digits.append(".")
            } else if !goesOn || !isGroupingSign(characters[end]) {
                break
            }
            end += 1
        }
        guard let value = Double(digits) else { return nil }
        let sign = characters[..<start].last { !$0.isWhitespace }
        let decimals = digits.firstIndex(of: ".").map { digits.distance(from: $0, to: digits.endIndex) - 1 } ?? 0
        return (
            sign == "-" || sign == "\u{2212}" ? -value : value, decimals,
            String(characters[end...].drop(while: \.isWhitespace))
        )
    }

    /// A digit of any script as the one `Double` reads.
    private static func digit(_ character: Character) -> Character? {
        guard character.unicodeScalars.first?.properties.numericType == .decimal, let value = character.wholeNumberValue else { return nil }
        return Character(String(value))
    }

    private static func isDecimalSign(_ character: Character) -> Bool {
        character == "." || character == "," || character == "\u{066B}"
    }

    private static func isGroupingSign(_ character: Character) -> Bool {
        character == "\u{066C}" || character == "'" || character == "\u{2019}" || character.isWhitespace
    }

    /// The invisible signs a language written from the right puts around a minus.
    private static func isMark(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { $0.properties.generalCategory == .format }
    }
}
