#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The type of a share card's captions: small capitals with wide spaces between them. Where a language's words are too
/// long for their room the letters get smaller and move together, and a caption that is still too long takes two lines.
nonisolated struct SpacedType {

    struct Look {
        let size: CGFloat
        let smallest: CGFloat
        let weight: StoryFont.Weight
        let kern: CGFloat
        var mayWrap = false

        static let caption = Look(size: 12, smallest: 9, weight: .bold, kern: 2.2, mayWrap: true)
        static let tableCaption = Look(size: 11, smallest: 8.5, weight: .bold, kern: 1.5)
        static let gridCaption = Look(size: 10, smallest: 8, weight: .bold, kern: 1.4)
        static let chrome = Look(size: 11, smallest: 8, weight: .heavy, kern: 3)

        /// The look on its way from full size, 0, to its smallest, 1, where a quarter of the spacing is left.
        fileprivate func type(at step: CGFloat, lines: Int = 1) -> SpacedType {
            SpacedType(
                font: .systemFont(ofSize: size - (size - smallest) * step, weight: weight), lines: lines,
                kern: kern * (1 - 0.75 * step)
            )
        }
    }

    let font: StoryFont
    let lines: Int
    private let kern: CGFloat

    /// The largest type of `look` in which every one of `strings` keeps to `width`.
    static func fitting(_ strings: [String], in width: CGFloat, look: Look) -> SpacedType {
        let steps = (0...10).map { CGFloat($0) / 10 }
        if let step = steps.first(where: { step in strings.allSatisfy { look.type(at: step).width(of: $0) <= width } }) {
            return look.type(at: step)
        }
        guard look.mayWrap else { return look.type(at: 1) }
        let step = steps.dropFirst(3).first { step in
            strings.allSatisfy { look.type(at: step).lineCount(of: $0, in: width) <= 2 }
        }
        return look.type(at: step ?? 1, lines: 2)
    }

    /// How far apart the letters of `string` stand. Not at all in Arabic, whose letters are joined, nor in Thai, whose words
    /// have no other space between them.
    func spacing(of string: String) -> CGFloat {
        let isJoined = string.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) || (0x0E00...0x0E7F).contains($0.value) }
        return isJoined ? 0 : kern
    }

    /// The width of `string` on one line, up to the end of its last letter.
    func width(of string: String) -> CGFloat {
        let kern = spacing(of: string)
        return (string as NSString).size(withAttributes: Self.attributes(font, kern: kern)).width - kern
    }

    /// `font` with `kern` points more between the letters. Where there are none to add the attribute stays out: a zero
    /// does not leave the letters alone, it switches the font's own kerning off, and the words come out wider than they
    /// were measured.
    static func attributes(_ font: StoryFont, kern: CGFloat) -> [NSAttributedString.Key: Any] {
        kern == 0 ? [.font: font] : [.font: font, .kern: kern]
    }

    /// How many lines `string` takes up at `width`, more than any caption may have where a word alone is too wide.
    func lineCount(of string: String, in width: CGFloat) -> Int {
        var lines: [String] = []
        for word in string.split(separator: " ").map(String.init) {
            guard self.width(of: word) <= width else { return .max }
            if let last = lines.last, self.width(of: last + " " + word) <= width {
                lines[lines.count - 1] = last + " " + word
            } else {
                lines.append(word)
            }
        }
        return lines.count
    }
}
