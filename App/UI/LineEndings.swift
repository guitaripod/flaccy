#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

extension NSParagraphStyle {

    /// A style whose lines end where those of a plain label do: a Korean word stays in one piece, and no paragraph ends
    /// on a line that holds a single word. A style made from scratch leaves both rules out.
    nonisolated static func endingLinesLikeALabel() -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineBreakStrategy = .standard
        return style
    }
}
