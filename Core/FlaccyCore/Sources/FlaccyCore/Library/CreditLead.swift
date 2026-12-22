import Foundation

/// What stands in a credit before the first of a set of separators, found without regard to case.
struct CreditLead: Sendable {

    private let separators: [String]
    private let asciiSeparators: [[UInt8]]

    init(cutAt separators: [String]) {
        self.separators = separators
        asciiSeparators = separators
            .filter { $0.utf8.allSatisfy { $0 < 0x80 } }
            .map { Array($0.utf8) }
    }

    /// The trimmed lead of `raw`, or all of `raw` when nothing stands before the first separator.
    func cut(_ raw: String) -> String {
        if let ascii = cutASCII(raw) { return ascii }
        var name = raw
        for separator in separators {
            if let range = name.range(of: separator, options: [.caseInsensitive]) {
                name = String(name[..<range.lowerBound])
            }
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? raw : trimmed
    }

    /// The full cut's answer for a plain ASCII credit: each separator is looked for in a lowercased copy, which for
    /// ASCII is exactly what the case-insensitive search matches, and the credit is cut at the same byte. Nil for a
    /// credit with any other character, which takes the full path.
    private func cutASCII(_ raw: String) -> String? {
        var bytes = Array(raw.utf8)
        guard bytes.allSatisfy({ $0 < 0x80 }) else { return nil }
        var lowered = bytes.map { (0x41...0x5A).contains($0) ? $0 + 0x20 : $0 }
        for separator in asciiSeparators {
            guard let cut = Self.firstOffset(of: separator, in: lowered) else { continue }
            bytes.removeSubrange(cut...)
            lowered.removeSubrange(cut...)
        }
        let trimmed = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? raw : trimmed
    }

    private static func firstOffset(of needle: [UInt8], in haystack: [UInt8]) -> Int? {
        guard !needle.isEmpty, haystack.count >= needle.count else { return nil }
        let first = needle[0]
        for start in 0...(haystack.count - needle.count) where haystack[start] == first {
            var matches = true
            for offset in 1..<needle.count where haystack[start + offset] != needle[offset] {
                matches = false
                break
            }
            if matches { return start }
        }
        return nil
    }
}
