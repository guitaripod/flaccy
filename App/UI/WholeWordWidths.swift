import FlaccyCore
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

extension WholeWords {

    /// How much smaller a text has to be drawn for its widest word, `widest` points wide, to fit into `width`: 1 when it
    /// fits as it is, never less than `smallest`. The word gets up to a point more than it needs, since one that fills
    /// its line to the last fraction may still be broken.
    static func scale(of widest: CGFloat, in width: CGFloat, smallest: CGFloat) -> CGFloat {
        guard width > 0, width < .greatestFiniteMagnitude, widest > width + 0.01 else { return 1 }
        return max(width / widest.rounded(.up), smallest)
    }

    static func widestPiece(of text: NSAttributedString) -> CGFloat {
        pieces(of: text.string).map { piece in
            let range = NSRange(piece.startIndex..<piece.endIndex, in: text.string)
            return text.attributedSubstring(from: range).size().width
        }.max() ?? 0
    }
}
