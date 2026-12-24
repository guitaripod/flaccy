import AppKit
import MidgarBoardUI

/// Source-list sidebar: Home above the Library and Discover groups with the way to the bug board at its foot, clear of
/// the player that floats over the window's lower edge, over the full-height window material, selection routed to the
/// content router.
final class SidebarViewController: NSViewController {

    var onSelect: ((SidebarSection) -> Void)?

    /// Told how wide the sidebar has to be for its longest row to show its whole name, which depends on the language and
    /// on the size the system gives sidebars.
    var onLeastWidthChange: ((CGFloat) -> Void)?

    private var leastWidth: CGFloat = 0
    private let outlineView = NSOutlineView()
    private let scrollView = NSScrollView()
    private let groups: [(title: String, sections: [SidebarSection])] = [
        (String(localized: "Library"), [.albums, .songs, .artists, .genres, .playlists]),
        (String(localized: "Discover"), [.wantlist, .charts, .yearInMusic, .listeningGuide]),
    ]

    override func loadView() {
        view = NSView()

        outlineView.style = .sourceList
        outlineView.headerView = nil
        outlineView.rowSizeStyle = .default
        outlineView.floatsGroupRows = false
        outlineView.allowsEmptySelection = false
        outlineView.dataSource = self
        outlineView.delegate = self

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("section"))
        column.isEditable = false
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column

        scrollView.documentView = outlineView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        let foot = MidgarBugBoard.sidebarFoot()
        foot.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(foot)
        MacThemeFillView(.sidebar).install(behind: view)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: foot.topAnchor),
            foot.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            foot.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            foot.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        outlineView.reloadData()
        outlineView.expandItem(nil, expandChildren: true)
        select(LaunchSectionSetting.section())
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let needed = widthOfLongestRow()
        guard needed > 0, needed != leastWidth else { return }
        leastWidth = needed
        onLeastWidthChange?(needed)
    }

    /// The words of the longest row with everything the list and its scroll view keep free beside them.
    private func widthOfLongestRow() -> CGFloat {
        let besideList = scrollView.bounds.width - scrollView.contentView.bounds.width
        let widths = (0..<outlineView.numberOfRows).compactMap { row -> CGFloat? in
            let room = outlineView.frameOfCell(atColumn: 0, row: row).width
            let cell = outlineView.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarRowCellView
            return cell.flatMap { room > 0 ? $0.fullWidth + outlineView.bounds.width - room : nil }
        }
        return widths.max().map { ceil($0 + besideList) } ?? 0
    }

    func select(_ section: SidebarSection) {
        let row = outlineView.row(forItem: section)
        guard row >= 0 else { return }
        outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }

    var visibleRowCount: Int {
        outlineView.numberOfRows
    }
}

extension SidebarViewController: NSOutlineViewDataSource {

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if item == nil { return groups.count + 1 }
        if let group = item as? String {
            return groups.first { $0.title == group }?.sections.count ?? 0
        }
        return 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if item == nil { return index == 0 ? SidebarSection.home : groups[index - 1].title }
        let group = item as? String ?? ""
        return groups.first { $0.title == group }?.sections[index] ?? SidebarSection.albums
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        item is String
    }
}

extension SidebarViewController: NSOutlineViewDelegate {

    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        item is String
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        item is SidebarSection
    }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        MacThemedRowView()
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        if let group = item as? String {
            let identifier = NSUserInterfaceItemIdentifier("group")
            let cell = outlineView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView
                ?? Self.makeGroupCell(identifier: identifier)
            cell.textField?.stringValue = group
            return cell
        }
        guard let section = item as? SidebarSection else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("row")
        let cell = outlineView.makeView(withIdentifier: identifier, owner: self) as? SidebarRowCellView
            ?? SidebarRowCellView(identifier: identifier)
        cell.configure(title: section.title, symbolName: section.symbolName)
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard let section = outlineView.item(atRow: outlineView.selectedRow) as? SidebarSection else { return }
        if !LibrarySearchState.query.isEmpty {
            LibrarySearchState.requestClear()
        }
        LaunchSectionSetting.remember(section)
        onSelect?(section)
    }

    private static func makeGroupCell(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = identifier

        let text = NSTextField(labelWithString: "")
        text.translatesAutoresizingMaskIntoConstraints = false
        text.lineBreakMode = .byTruncatingTail
        cell.addSubview(text)
        cell.textField = text

        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            text.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}

/// A sidebar row whose icon is deliberately not the cell's `imageView`.
/// `NSTableCellView` re-applies a symbol configuration to its `imageView` from
/// inside its own layout pass, which dirties the constraints it is being laid
/// out against; under the zoom host's scaled bounds that loops until AppKit
/// aborts with an exception. Owning the icon keeps AppKit out of it, so the
/// tint that the cell would have followed for selection is applied here.
final class SidebarRowCellView: NSTableCellView {

    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyDown
        icon.symbolConfiguration = .init(pointSize: 15, weight: .regular)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        addSubview(icon)
        addSubview(label)
        textField = label

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 20),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        applyTint()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyTint() }
    }

    /// How wide the row is with its whole name, which macOS sets bolder while the row is selected.
    var fullWidth: CGFloat {
        let selected = NSTextField(labelWithString: label.stringValue)
        selected.font = .systemFont(ofSize: label.font?.pointSize ?? NSFont.systemFontSize, weight: .semibold)
        return 2 + 20 + 6 + max(label.intrinsicContentSize.width, selected.intrinsicContentSize.width) + 4
    }

    func configure(title: String, symbolName: String) {
        label.stringValue = title
        icon.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)
    }

    /// The symbol, and under a theme the name too, in the color that reads on the emphasized selection: a name in the
    /// system's label color turns white there by itself, one in a theme's does not.
    private func applyTint() {
        let emphasized = backgroundStyle == .emphasized
        let themed = ThemePalettes.isPainting
        let onSelection: NSColor = themed ? .flaccyOnAccent : .alternateSelectedControlTextColor
        icon.contentTintColor = emphasized ? onSelection : .flaccyLabel
        label.textColor = emphasized && themed ? onSelection : .labelColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyTint()
    }
}
