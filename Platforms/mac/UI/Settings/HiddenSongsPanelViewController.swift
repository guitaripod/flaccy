import AppKit
import FlaccyCore
import FlaccyEngine

/// The Mac sheet that lists every song the person hid and shows the selected ones, or all of them, again.
final class HiddenSongsPanelViewController: NSViewController {

    private static let size = NSSize(width: 480, height: 420)

    private let table = NSTableView()
    private let emptyLabel = NSTextField(labelWithString: HiddenSongsCopy.none)
    private let showButton = NSButton(title: HiddenSongsCopy.showAgain, target: nil, action: nil)
    private let showAllButton = NSButton(title: HiddenSongsCopy.showAll, target: nil, action: nil)
    private var songs: [HiddenSong] = []
    private var observer: NSObjectProtocol?

    override func loadView() {
        view = NSView()
        view.setAccessibilityIdentifier("hiddenSongs.sheet")
        let heading = NSTextField(labelWithString: HiddenSongsCopy.title)
        heading.font = .systemFont(ofSize: 15, weight: .semibold)
        let note = NSTextField(wrappingLabelWithString: HiddenSongsCopy.footer)
        note.font = .systemFont(ofSize: 12)
        note.textColor = .secondaryLabelColor
        let scroll = listScroll()
        let stack = NSStackView(views: [heading, note, scroll, buttons()])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 20, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.topAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            view.widthAnchor.constraint(equalToConstant: Self.size.width),
            view.heightAnchor.constraint(equalToConstant: Self.size.height),
            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
        for row in stack.arrangedSubviews {
            row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -48).isActive = true
        }
        observer = NotificationCenter.default.addObserver(
            forName: Library.didUpdateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        reload()
    }

    private func listScroll() -> NSScrollView {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("song"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 40
        table.target = self
        table.doubleAction = #selector(showSelected)
        table.setAccessibilityLabel(HiddenSongsCopy.title)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        return scroll
    }

    private func buttons() -> NSStackView {
        showButton.target = self
        showButton.action = #selector(showSelected)
        showAllButton.target = self
        showAllButton.action = #selector(showAll)
        let done = NSButton(title: ServerMoveCopy.done, target: self, action: #selector(close))
        done.keyEquivalent = "\r"
        for button in [showButton, showAllButton, done] { button.bezelStyle = .rounded }
        let row = NSStackView()
        row.setViews([showButton, showAllButton], in: .leading)
        row.setViews([done], in: .trailing)
        row.spacing = 10
        return row
    }

    private func reload() {
        songs = HiddenSongs.all()
        table.reloadData()
        emptyLabel.isHidden = !songs.isEmpty
        showAllButton.isEnabled = !songs.isEmpty
        showButton.isEnabled = !table.selectedRowIndexes.isEmpty
    }

    @objc private func showSelected() {
        show(table.selectedRowIndexes.compactMap { songs.indices.contains($0) ? songs[$0] : nil })
    }

    @objc private func showAll() {
        show(songs)
    }

    @objc private func close() {
        dismiss(nil)
    }

    private func show(_ hidden: [HiddenSong]) {
        guard !hidden.isEmpty else { return }
        Task { [weak self] in
            guard await !HiddenSongs.show(keys: hidden.map(\.key)) else { return }
            MacToast.show(HiddenSongsCopy.failed, style: .error, in: self?.view.window)
        }
    }
}

extension HiddenSongsPanelViewController: NSTableViewDataSource, NSTableViewDelegate {

    func numberOfRows(in tableView: NSTableView) -> Int {
        songs.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard songs.indices.contains(row) else { return nil }
        let song = songs[row].song
        let title = NSTextField(labelWithString: song.title)
        title.font = .systemFont(ofSize: 13)
        let detail = NSTextField(labelWithString: HiddenSongsCopy.detail(song))
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        let words = NSStackView(views: [title, detail])
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 1
        for label in [title, detail] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        words.translatesAutoresizingMaskIntoConstraints = false
        let cell = NSTableCellView()
        cell.addSubview(words)
        NSLayoutConstraint.activate([
            words.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            words.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
            words.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        showButton.isEnabled = !table.selectedRowIndexes.isEmpty
    }
}
