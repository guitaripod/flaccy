import AppKit
import FlaccyCore

/// Keeps a table as wide as the window that holds it: its columns of words share the room the other columns leave. Once somebody
/// drags the edge of a column the widths are theirs, and the table leaves them alone from then on.
final class MacColumnSpread: NSObject {

    private let table: NSTableView
    private let scrollView: NSScrollView
    private let columns: [NSTableColumn]
    private let shares: [ColumnSpread.Column]
    private let byHandKey: String
    private var isSpreading = false
    private var isByHand: Bool {
        didSet { UserDefaults.standard.set(isByHand, forKey: byHandKey) }
    }

    /// `least` names the columns that give and take, with the narrowest each may get by itself. The table still has its columns'
    /// natural widths here; `restore` then brings back the widths of the last launch, and any other than the natural ones come
    /// from a person when no launch has noted yet whose they are.
    init(_ table: NSTableView, in scrollView: NSScrollView, least: KeyValuePairs<String, CGFloat>, savedAs name: String, restore: () -> Void) {
        let found = least.compactMap { name, least in
            table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(name)).map {
                (column: $0, share: ColumnSpread.Column(natural: $0.width, least: least))
            }
        }
        restore()
        let changed = found.contains { abs($0.column.width - $0.share.natural) > 0.5 }
        let key = "\(name).widthsByHand"
        let byHand = UserDefaults.standard.object(forKey: key) as? Bool ?? changed
        UserDefaults.standard.set(byHand, forKey: key)
        self.table = table
        self.scrollView = scrollView
        columns = found.map(\.column)
        shares = found.map(\.share)
        byHandKey = key
        isByHand = byHand
        super.init()
        scrollView.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(spread), name: NSView.frameDidChangeNotification, object: scrollView.contentView
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(columnDidResize), name: NSTableView.columnDidResizeNotification, object: table
        )
    }

    @objc private func columnDidResize() {
        guard !isSpreading, !isByHand else { return }
        if isHeadingInUse { isByHand = true } else { spread() }
    }

    /// Whether the person is dragging a column's edge now or has just clicked it twice.
    private var isHeadingInUse: Bool {
        guard let header = table.headerView else { return false }
        if header.resizedColumn >= 0 { return true }
        guard let event = NSApplication.shared.currentEvent, event.window === table.window,
              [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains(event.type) else { return false }
        return header.bounds.contains(header.convert(event.locationInWindow, from: nil))
    }

    @objc private func spread() {
        guard !isByHand, let last = table.tableColumns.indices.last else { return }
        table.columnAutoresizingStyle = .noColumnAutoresizing
        let insets = scrollView.contentInsets
        let room = scrollView.contentView.bounds.width - insets.left - insets.right
        guard room > 0 else { return }
        let whole = table.rect(ofColumn: last).maxX + table.rect(ofColumn: 0).minX
        let others = whole - columns.reduce(0) { $0 + $1.width }
        isSpreading = true
        defer { isSpreading = false }
        for (column, width) in zip(columns, ColumnSpread.widths(of: shares, filling: room - others)) where column.width != width {
            column.width = width
        }
    }
}
