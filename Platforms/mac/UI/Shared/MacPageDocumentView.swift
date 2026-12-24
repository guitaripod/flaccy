import AppKit

/// What a page scrolls: laid out from the top down, and telling the page whenever its width changes.
///
/// A controller's `viewDidLayout` comes too early to arrange a page by. The views inside its scroll view still have the widths of
/// the pass before, so a page beside a queue that just opened stays arranged for the wider one.
final class MacPageDocumentView: NSView {

    var onWidthChange: ((CGFloat) -> Void)?

    private var reportedWidth: CGFloat = -1

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        guard bounds.width != reportedWidth else { return }
        reportedWidth = bounds.width
        onWidthChange?(bounds.width)
    }
}
