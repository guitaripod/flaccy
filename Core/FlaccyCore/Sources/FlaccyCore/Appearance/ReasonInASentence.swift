import Foundation

extension String {

    /// The text without the full stop at its end, for a reason that stands inside a sentence which brings its own: the
    /// system's error texts are whole sentences. Dots that say something was left out stay.
    public var withoutFullStop: String {
        let text = trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = text.last, ".\u{3002}\u{FF0E}".contains(last), !text.hasSuffix("..") else { return text }
        return String(text.dropLast())
    }
}
