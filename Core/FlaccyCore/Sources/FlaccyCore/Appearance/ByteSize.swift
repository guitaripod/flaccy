import Foundation

extension ByteCountFormatter {

    /// The size of a file in words, such as "37.9 GB".
    public static func size(_ bytes: Int64) -> String {
        withoutClosingPeriod(string(fromByteCount: bytes, countStyle: .file))
    }

    /// `bytes` in words, the way this formatter is set.
    public func size(_ bytes: Int64) -> String {
        Self.withoutClosingPeriod(string(fromByteCount: bytes))
    }

    /// Arabic units are abbreviations that end in a period, and a sentence that closed with a size closed with two.
    static func withoutClosingPeriod(_ text: String) -> String {
        var scalars = text.unicodeScalars[...]
        if scalars.last == "\u{200F}" { scalars.removeLast() }
        guard scalars.last == "." else { return text }
        return String(String.UnicodeScalarView(scalars.dropLast()))
    }
}
