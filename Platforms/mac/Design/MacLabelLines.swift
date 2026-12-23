import AppKit

extension NSTextField {

    /// Wraps the text over at most `lines` lines and ends the last one in "…" when there is more. A Mac label whose
    /// line break mode truncates the tail shows a single line however many it may have, and one that wraps stops
    /// after its last line without a sign that anything is missing.
    func wrap(atMost lines: Int) {
        lineBreakMode = .byWordWrapping
        maximumNumberOfLines = lines
        cell?.truncatesLastVisibleLine = true
    }
}
