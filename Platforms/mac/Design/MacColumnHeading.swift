import AppKit

extension NSTableColumn {

    private static let sortArrowWidth: CGFloat = 14

    /// The width at which the column's heading shows all its words, with the arrow beside them once the table is sorted by
    /// it. The columns' own widths are set for the English words.
    var headingWidth: CGFloat {
        headerCell.cellSize.width.rounded(.up) + (sortDescriptorPrototype == nil ? 0 : Self.sortArrowWidth)
    }
}
