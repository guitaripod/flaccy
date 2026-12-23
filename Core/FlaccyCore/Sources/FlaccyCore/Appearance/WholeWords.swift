import Foundation

/// Where a line may end without cutting a word in two. A label or a button that is narrower than a word breaks it at any
/// letter, so whoever sizes a title asks here for the stretches that have to stay in one piece.
public enum WholeWords {

    /// The stretches of `text` no line should end inside, without the spaces around them: each word, each part of a
    /// hyphenated one, and the words of scripts that part them with nothing, such as Japanese and Thai.
    public static func pieces(of text: String) -> [Substring] {
        let words = wordRanges(in: text)
        var pieces: [Substring] = []
        var start = 0
        for end in lineEnds(in: text) where !words.contains(where: { $0.lowerBound < end && end < $0.upperBound }) {
            let piece = text[index(start, in: text)..<index(end, in: text)].trimmingSpaces()
            start = end
            guard !piece.isEmpty else { continue }
            if let last = pieces.last, last.endIndex == piece.startIndex, piece.isOnlySigns {
                pieces[pieces.count - 1] = text[last.startIndex..<piece.endIndex]
            } else {
                pieces.append(piece)
            }
        }
        return pieces
    }

    /// Every place a line of `text` may end by the rules of its script, the end of the text included, in UTF-16.
    private static func lineEnds(in text: String) -> [Int] {
        let whole = text as CFString
        let range = CFRange(location: 0, length: CFStringGetLength(whole))
        guard range.length > 0,
              let tokenizer = CFStringTokenizerCreate(nil, whole, range, kCFStringTokenizerUnitLineBreak, nil) else { return [] }
        var ends: [Int] = []
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            let token = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            ends.append(token.location + token.length)
        }
        if ends.last != range.length { ends.append(range.length) }
        return ends
    }

    private static func wordRanges(in text: String) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, range, _, _ in
            ranges.append(range.lowerBound.utf16Offset(in: text)..<range.upperBound.utf16Offset(in: text))
        }
        return ranges
    }

    private static func index(_ offset: Int, in text: String) -> String.Index {
        String.Index(utf16Offset: offset, in: text)
    }
}

private extension Substring {

    /// A quotation mark that closes in one language opens in another, so a line may end before it by the common rules. It
    /// belongs to the word it touches.
    var isOnlySigns: Bool {
        !contains { $0.isLetter || $0.isNumber }
    }

    func trimmingSpaces() -> Substring {
        let head = drop(while: \.isWhitespace)
        guard let last = head.lastIndex(where: { !$0.isWhitespace }) else { return head }
        return head[...last]
    }
}
