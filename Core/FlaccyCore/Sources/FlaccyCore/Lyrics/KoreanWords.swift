import Foundation

/// Korean is written in words parted by spaces, yet text engines let a line end between any two of its syllables, as it
/// may between two Chinese characters. A label keeps the words whole by itself; whoever breaks lines by hand asks here.
///
/// Mirrored in Rust as `linux/shared/src/lyrics/korean_words.rs`, which counts in bytes.
public enum KoreanWords {

    /// The Korean words of `text` that a line could end in the middle of, as UTF-16 ranges: letters and digits side by
    /// side, more than one of them and at least one of them Korean, so "Love를" and "2024년에" are one word each.
    public static func ranges(in text: String) -> [Range<Int>] {
        text.unicodeScalars.split { !isLetterOrDigit($0) }
            .filter { $0.count > 1 && $0.contains(where: isHangul) }
            .map { $0.startIndex.utf16Offset(in: text)..<$0.endIndex.utf16Offset(in: text) }
    }

    private static func isHangul(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x1100...0x11FF, 0x3130...0x318F, 0xA960...0xA97F, 0xAC00...0xD7FF: true
        default: false
        }
    }

    /// Whether the character is a letter or a digit of a script that parts its words with spaces, which leaves out
    /// Chinese characters and kana.
    private static func isLetterOrDigit(_ scalar: Unicode.Scalar) -> Bool {
        if isHangul(scalar) { return true }
        switch scalar.value {
        case 0x2E80...0xA4CF, 0xF900...0xFAFF, 0xFF66...0xFF9D, 0x20000...0x3FFFF: return false
        default: return scalar.properties.isAlphabetic || scalar.properties.numericType != nil
        }
    }
}
