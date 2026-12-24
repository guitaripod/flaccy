import AppKit
import FlaccyCore

extension NSTableView {

    /// Reads every row again and leaves the selection on what it was on, which `reloadData()` alone forgets, and with it
    /// the keyboard's place in the list. `before` and `after` name what stands in each row.
    func reloadData<Name: Hashable>(keepingSelectionFrom before: [Name], to after: [Name]) {
        let rows = KeptRows.selection(selectedRowIndexes, from: before, to: after)
        reloadData()
        let selectable = rows.filteredIndexSet { delegate?.tableView?(self, shouldSelectRow: $0) ?? true }
        selectRowIndexes(selectable, byExtendingSelection: false)
    }
}
