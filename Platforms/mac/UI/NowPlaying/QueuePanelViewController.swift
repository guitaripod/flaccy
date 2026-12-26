import AppKit
import Combine
import MidgarCore
import UniformTypeIdentifiers

/// The queue panel used both as the window inspector and on the stage of the full-window player: History (dimmed, click
/// jumps back), the highlighted Now Playing card with animated bars, and a drag-reorderable Up Next group with a clear
/// button and time-remaining summary. The player leaves out the song it shows beside the panel, sets the rows larger
/// and runs them on under its controls.
final class QueuePanelViewController: NSViewController {

    private enum Row {
        case header(String)
        case upNextHeader
        case track(index: Int, group: QueueRowGroup)
    }

    private let player: AudioPlaying = AudioPlayer.shared
    private var rows: [Row] = []
    private var isActive = true
    private var needsReload = false
    /// A pin asked for before the panel had a viewport to pin against; retried
    /// once it is laid out, so opening the queue never lands on the history.
    private var pinPending = false
    private let tableView = QueueTableView()
    private var downloads: AnyCancellable?
    private let scrollView = NSScrollView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: String(localized: "Nothing queued — play an album to fill Up Next."))
    private let onStage: Bool
    /// The room over the heading at rest, where the panel's top fades.
    private static let headingRoom: CGFloat = 14
    private let edgeMask = PlayerEdgeMask()
    private var footRest: CGFloat = 0
    private var footShowing: CGFloat = 0
    private static let dragType = NSPasteboard.PasteboardType("com.midgarcorp.flaccy.mac.queue-row")

    init(onStage: Bool = false) {
        self.onStage = onStage
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = FlippedView()
        if onStage {
            view.wantsLayer = true
            view.layer?.mask = edgeMask.layer
        }

        tableView.style = .plain
        tableView.headerView = nil
        tableView.rowHeight = 52
        tableView.backgroundColor = .clear
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)
        tableView.registerForDraggedTypes([Self.dragType])
        tableView.setDraggingSourceOperationMask(.move, forLocal: true)
        tableView.menu = NSMenu()
        tableView.menu?.delegate = self
        tableView.onDeleteRow = { [weak self] row in
            self?.deleteRow(row)
        }
        tableView.onOpenRow = { [weak self] row in self?.jump(toRow: row) }
        tableView.setAccessibilityLabel(String(localized: "Queue"))

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("queue"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = !onStage
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.isSelectable = false
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -footRest / 2),
            emptyLabel.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -40),
        ])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(queueChanged), name: AudioPlayer.queueDidChange, object: nil)
        center.addObserver(self, selector: #selector(trackChanged), name: AudioPlayer.trackDidChange, object: nil)
        center.addObserver(self, selector: #selector(queueChanged), name: Library.tracksRevised, object: nil)
        downloads = RemoteDownloadQueue.marksDidChange.sink { [weak self] in self?.refreshDownloads() }
        center.addObserver(self, selector: #selector(playbackStateChanged), name: AudioPlayer.playbackStateDidChange, object: nil)
        scrollView.automaticallyAdjustsContentInsets = false
        reload()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// Called by the immersive Now Playing view when this panel's column shows or
    /// hides, so a hidden queue column stops rebuilding its table. Defaults to
    /// active for the always-on window inspector.
    func setActive(_ active: Bool) {
        guard isActive != active else { return }
        isActive = active
        if active {
            // Revealing the panel is itself a reason to show what's playing.
            if needsReload || rows.isEmpty { reload() } else { pinNowPlayingToTop() }
        }
    }

    /// Lists a queue that changed while the panel was closed, before anybody asks to see it.
    func catchUp() {
        guard !isActive, needsReload || rows.isEmpty else { return }
        isActive = true
        reload()
        isActive = false
    }

    /// `rest` is how much of the panel's foot the player's controls cover where they usually stand, which leaves room
    /// to scroll the last song clear of them; `showing` is how much they cover now, which only fades the rows.
    func setFoot(rest: CGFloat, showing: CGFloat, animated: Bool) {
        footRest = rest
        footShowing = showing
        guard isViewLoaded, onStage else { return }
        edgeMask.fit(view.bounds.size, covered: showing, animated: animated)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        if onStage { edgeMask.fit(view.bounds.size, covered: footShowing) }
        if pinPending {
            pinNowPlayingToTop()
        }
    }

    @objc private func queueChanged() {
        reload(pinNowPlaying: false)
    }

    @objc private func trackChanged() {
        reload()
    }

    @objc private func playbackStateChanged() {
        guard let currentRow = rows.firstIndex(where: {
            if case .track(_, .current) = $0 { return true } else { return false }
        }) else { return }
        if let cell = tableView.view(atColumn: 0, row: currentRow, makeIfNecessary: false) as? QueueTrackCellView {
            cell.setPlaying(player.isPlaying)
        }
    }

    private func reload(pinNowPlaying: Bool = true) {
        guard isActive else {
            needsReload = true
            return
        }
        needsReload = false
        let offset = scrollView.contentView.bounds.origin.y
        let selected = queueIndex(ofRow: tableView.selectedRow)
        rows = Self.buildRows(queue: player.queue, currentIndex: player.currentIndex, leavesOutCurrent: onStage)
        emptyLabel.isHidden = !player.queue.isEmpty
        tableView.reloadData()
        select(queueIndex: selected)
        if pinNowPlaying {
            pinNowPlayingToTop()
        } else {
            restore(offset: offset)
        }
        MidgarLog.debug("Queue panel reload: \(rows.count) rows, table frame \(tableView.frame)", category: .ui)
    }

    /// Draws the rows in view again, whose songs may have arrived.
    private func refreshDownloads() {
        guard isActive else { return }
        let visible = tableView.rows(in: tableView.visibleRect)
        guard visible.length > 0 else { return }
        tableView.reloadData(
            forRowIndexes: IndexSet(integersIn: visible.location..<(visible.location + visible.length)),
            columnIndexes: IndexSet(integer: 0)
        )
    }

    private static func buildRows(queue: [Track], currentIndex: Int, leavesOutCurrent: Bool) -> [Row] {
        guard !queue.isEmpty else { return [] }
        var rows: [Row] = []
        if currentIndex > 0 {
            rows.append(.header(String(localized: "History")))
            for index in 0..<currentIndex {
                rows.append(.track(index: index, group: .history))
            }
        }
        if currentIndex < queue.count, !leavesOutCurrent {
            rows.append(.header(String(localized: "Now Playing")))
            rows.append(.track(index: currentIndex, group: .current))
        }
        if currentIndex + 1 < queue.count || leavesOutCurrent {
            rows.append(.upNextHeader)
        }
        if currentIndex + 1 < queue.count {
            for index in (currentIndex + 1)..<queue.count {
                rows.append(.track(index: index, group: .upNext))
            }
        }
        return rows
    }

    /// Puts the Now Playing heading at the top of the queue viewport, so what is
    /// playing reads first and the history sits just above it, one scroll away.
    /// Merely making the row visible leaves it wherever it happens to land, and
    /// deep into a queue that is off the bottom of the panel entirely. Room is
    /// left below the last row, so the heading gets there even when little or
    /// nothing follows. It is measured from the rows: a table shorter than the
    /// panel is stretched to fill it, and measured from the table the heading
    /// stopped short, with the edge of the last played cover over it.
    private func pinNowPlayingToTop() {
        guard let anchor = nowPlayingHeadingRow() else {
            pinPending = false
            return
        }
        tableView.layoutSubtreeIfNeeded()
        let clip = scrollView.contentView
        let viewport = clip.bounds.height
        guard viewport > 1, tableView.numberOfRows == rows.count else {
            pinPending = true
            return
        }
        let top = tableView.rect(ofRow: anchor).minY - (onStage ? Self.headingRoom : 0)
        let below = tableView.rect(ofRow: rows.count - 1).maxY - top
        scrollView.contentInsets.bottom = max(footRest, viewport - below)
        tableView.layoutSubtreeIfNeeded()
        scrollView.contentInsets.top = onStage ? Self.headingRoom : 0
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: top))
        scrollView.reflectScrolledClipView(clip)
        pinPending = false
    }

    /// The "Now Playing" heading, falling back to the track row itself, or what comes next where the song is left out.
    private func nowPlayingHeadingRow() -> Int? {
        if onStage {
            return rows.firstIndex { if case .upNextHeader = $0 { true } else { false } }
        }
        guard let currentRow = rows.firstIndex(where: {
            if case .track(_, .current) = $0 { return true } else { return false }
        }) else { return nil }
        if currentRow > 0, case .header = rows[currentRow - 1] {
            return currentRow - 1
        }
        return currentRow
    }

    /// Leaves the reader where they were through a rebuild they didn't ask for —
    /// loving a track or removing a row shouldn't throw them back up the queue.
    private func restore(offset: CGFloat) {
        let clip = scrollView.contentView
        let viewport = clip.bounds.height
        let ceiling = max(0, tableView.bounds.height + scrollView.contentInsets.bottom - viewport)
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: min(offset, ceiling)))
        scrollView.reflectScrolledClipView(clip)
    }

    private func upNextSummary() -> String {
        let upcoming = player.upNext
        guard !upcoming.isEmpty else { return onStage ? String(localized: "Nothing after this song") : "" }
        let seconds = upcoming.reduce(0.0) { $0 + $1.duration }
        let time = LengthCopy.length(minutes: max(1, Int(seconds / 60)))
        return String(localized: "\(upcoming.count) tracks · \(time)").dotsKept
    }

    /// A click plays the song it falls on, and leaves no row marked: the mark is the keyboard's place in the list.
    @objc private func rowClicked() {
        let row = tableView.clickedRow
        tableView.deselectAll(nil)
        jump(toRow: row)
    }

    private func jump(toRow row: Int) {
        guard rows.indices.contains(row), case .track(let index, let group) = rows[row], group != .current else { return }
        player.jumpToIndex(index)
        MidgarLog.info("Queue panel jump to index \(index)", category: .ui)
    }

    private func queueIndex(ofRow row: Int) -> Int? {
        guard rows.indices.contains(row), case .track(let index, _) = rows[row] else { return nil }
        return index
    }

    /// Puts the keyboard's mark back on the song it stood on, or on the one that moved up into the place of a removed one.
    private func select(queueIndex: Int?) {
        guard let queueIndex, !player.queue.isEmpty else { return tableView.deselectAll(nil) }
        let kept = min(queueIndex, player.queue.count - 1)
        guard let row = rows.indices.first(where: { self.queueIndex(ofRow: $0) == kept }) else { return }
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }

    @objc private func clearUpNext() {
        player.clearUpNext()
    }

    private func deleteRow(_ row: Int) {
        guard row >= 0, row < rows.count, case .track(let index, .upNext) = rows[row] else { return }
        player.removeFromQueue(at: index)
    }

    private func track(atRow row: Int) -> (track: Track, index: Int)? {
        guard row >= 0, row < rows.count, case .track(let index, _) = rows[row],
              index < player.queue.count else { return nil }
        return (player.queue[index], index)
    }
}

extension QueuePanelViewController: NSTableViewDataSource, NSTableViewDelegate {

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .header: 30
        case .upNextHeader: onStage ? 54 : 46
        case .track(_, .current): 60
        case .track: onStage ? 60 : 52
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let title):
            let cell = tableView.reusableView(id: "header") { QueueHeaderCellView(large: onStage) }
            cell.configure(title: title, summary: nil, showsClear: false, target: nil, action: nil)
            return cell
        case .upNextHeader:
            let cell = tableView.reusableView(id: "header") { QueueHeaderCellView(large: onStage) }
            cell.configure(
                title: String(localized: "Up Next"), summary: upNextSummary(), showsClear: !player.upNext.isEmpty,
                target: self, action: #selector(clearUpNext)
            )
            return cell
        case .track(let index, let group):
            guard index < player.queue.count else { return nil }
            let cell = tableView.reusableView(id: "track") { QueueTrackCellView(large: onStage) }
            cell.configure(track: player.queue[index], group: group)
            if group == .current { cell.setPlaying(player.isPlaying) }
            return cell
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        queueIndex(ofRow: row) != nil
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        tableView.reusableView(id: "row") { QueueRowView() }
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard case .track(let index, .upNext) = rows[row] else { return nil }
        let item = NSPasteboardItem()
        item.setString("\(index)", forType: Self.dragType)
        return item
    }

    func tableView(
        _ tableView: NSTableView, validateDrop info: NSDraggingInfo,
        proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation
    ) -> NSDragOperation {
        guard dropOperation == .above, queueIndex(forDropRow: row) != nil else { return [] }
        return .move
    }

    func tableView(
        _ tableView: NSTableView, acceptDrop info: NSDraggingInfo,
        row: Int, dropOperation: NSTableView.DropOperation
    ) -> Bool {
        guard let sourceString = info.draggingPasteboard.string(forType: Self.dragType),
              let sourceIndex = Int(sourceString),
              var destination = queueIndex(forDropRow: row) else { return false }
        if destination > sourceIndex { destination -= 1 }
        guard destination != sourceIndex else { return false }
        player.moveInQueue(from: sourceIndex, to: destination)
        MidgarLog.info("Queue panel reorder \(sourceIndex) -> \(destination)", category: .ui)
        return true
    }

    /// Maps a drop gap (row boundary) to the queue index a dragged track would
    /// occupy, allowing drops only within the Up Next group (including its end).
    private func queueIndex(forDropRow row: Int) -> Int? {
        let firstUpNext = player.currentIndex + 1
        guard firstUpNext < player.queue.count else { return nil }
        if row >= rows.count {
            return player.queue.count
        }
        switch rows[row] {
        case .track(let index, .upNext):
            return index
        default:
            if row > 0, case .track(let previous, .upNext) = rows[row - 1] {
                return previous + 1
            }
            return nil
        }
    }
}

extension QueuePanelViewController: NSMenuDelegate {

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let (track, index) = track(atRow: tableView.clickedRow) else { return }

        var options = MacTrackMenuFactory.TrackOptions()
        options.includePlay = false
        options.includeQueueActions = false
        if index != player.currentIndex {
            options.removeFromQueue = { [weak self] in self?.player.removeFromQueue(at: index) }
        }
        let songMenu = MacTrackMenuFactory.menu(for: track, anchor: tableView, options: options)
        for item in songMenu.items {
            songMenu.removeItem(item)
            menu.addItem(item)
        }
    }
}

enum QueueRowGroup {
    case history
    case current
    case upNext
}

/// A row that shows the keyboard's place in the queue as a ring around the song, and nothing while the keyboard is elsewhere.
private final class QueueRowView: NSTableRowView {

    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func drawSelection(in dirtyRect: NSRect) {
        guard isEmphasized else { return }
        let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 7, dy: 2), xRadius: ThemeShape.radius(9), yRadius: ThemeShape.radius(9))
        ring.lineWidth = 2
        NSColor.flaccyAccent.setStroke()
        ring.stroke()
    }
}

/// Table that forwards Return and the delete key to closures so a song can be
/// played, and an Up Next row removed, from the keyboard.
final class QueueTableView: NSTableView {

    var onOpenRow: ((Int) -> Void)?
    var onDeleteRow: ((Int) -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.isReturn, selectedRow >= 0 {
            onOpenRow?(selectedRow)
            return
        }
        if event.charactersIgnoringModifiers == String(UnicodeScalar(NSDeleteCharacter)!) ||
            event.specialKey == .deleteForward {
            let row = selectedRow >= 0 ? selectedRow : clickedRow
            if row >= 0 {
                onDeleteRow?(row)
                return
            }
        }
        super.keyDown(with: event)
    }

    override var acceptsFirstResponder: Bool { true }
}

extension NSTableView {
    func reusableView<T: NSView>(id: String, make: () -> T) -> T {
        let identifier = NSUserInterfaceItemIdentifier(id)
        if let view = makeView(withIdentifier: identifier, owner: nil) as? T {
            return view
        }
        let view = make()
        view.identifier = identifier
        return view
    }
}

final class QueueHeaderCellView: NSView {

    private let titleLabel = NSTextField(labelWithString: "")
    private let summaryLabel = NSTextField(labelWithString: "")
    private let clearButton = NSButton(title: String(localized: "Clear"), target: nil, action: nil)
    private let isLarge: Bool

    init(large: Bool = false) {
        isLarge = large
        super.init(frame: .zero)
                summaryLabel.font = .systemFont(ofSize: large ? 11.5 : 10)
        summaryLabel.textColor = .secondaryLabelColor
        clearButton.bezelStyle = .accessoryBarAction
        clearButton.controlSize = .small
        clearButton.font = .systemFont(ofSize: 11, weight: .medium)

        let textColumn = NSStackView(views: [titleLabel, summaryLabel])
        textColumn.orientation = .vertical
        textColumn.alignment = .leading
        textColumn.spacing = 1

        let row = NSStackView(views: [textColumn, NSView(), clearButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 2, right: 12)
        row.keepInsetsAcross()
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(title: String, summary: String?, showsClear: Bool, target: AnyObject?, action: Selector?) {
        let leads = isLarge && summary != nil
        titleLabel.stringValue = leads ? title : title.localizedUppercase
        titleLabel.font = .systemFont(ofSize: leads ? 19 : 12, weight: .bold)
        titleLabel.textColor = leads ? .labelColor : .secondaryLabelColor
        summaryLabel.stringValue = summary ?? ""
        summaryLabel.isHidden = (summary ?? "").isEmpty
        clearButton.isHidden = !showsClear
        clearButton.target = target
        clearButton.action = action
    }
}

final class QueueTrackCellView: NSView {

    private let artworkView = NSImageView()
    private let artworkContainer = NSView()
    private let placeholder = CAGradientLayer()
    private let titleLabel = NSTextField(labelWithString: "")
    private let badges = MacTitleBadges()
    private lazy var titleRow = NSStackView(views: [titleLabel, badges])
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let bars = PlayingBarsView()
    private let card = NSView()
    private var artworkKey: String?
    private var artworkTrack: Track?
    private var artworkObserver: ArtworkChangeObserver?

    private let titleSize: CGFloat

    init(large: Bool = false) {
        titleSize = large ? 14 : 12
        super.init(frame: .zero)
        wantsLayer = true
        artworkObserver = ArtworkChangeObserver { [weak self] in self?.coverChanged($0) }

        card.wantsLayer = true
        card.layer?.themedCornerRadius = 10
        card.layer?.cornerCurve = .continuous
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        artworkContainer.wantsLayer = true
        artworkContainer.shapeAsCover(radius: 6)
        artworkContainer.layer?.masksToBounds = true
        artworkContainer.layer?.addSublayer(placeholder)
        artworkView.imageScaling = .scaleProportionallyUpOrDown
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        artworkContainer.addSubview(artworkView)
        artworkContainer.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: titleSize, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 6
        subtitleLabel.font = .systemFont(ofSize: large ? 11.5 : 10)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingTail

        let text = NSStackView(views: [titleRow, subtitleLabel])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 1

        bars.setContentHuggingPriority(.required, for: .horizontal)
        let row = NSStackView(views: [artworkContainer, text, NSView(), bars])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 10)
        row.keepInsetsAcross()
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
            row.topAnchor.constraint(equalTo: card.topAnchor),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            artworkContainer.widthAnchor.constraint(equalToConstant: large ? 44 : 36),
            artworkContainer.heightAnchor.constraint(equalToConstant: large ? 44 : 36),
            artworkView.topAnchor.constraint(equalTo: artworkContainer.topAnchor),
            artworkView.leadingAnchor.constraint(equalTo: artworkContainer.leadingAnchor),
            artworkView.trailingAnchor.constraint(equalTo: artworkContainer.trailingAnchor),
            artworkView.bottomAnchor.constraint(equalTo: artworkContainer.bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeholder.frame = artworkContainer.bounds
        CATransaction.commit()
    }

    func configure(track: Track, group: QueueRowGroup) {
        titleLabel.stringValue = track.title
        subtitleLabel.stringValue = track.artist
        let newMix = track.showsNewMix
        let download = track.downloadMark
        badges.apply(newMix: newMix, download: download)
        titleLabel.setAccessibilityLabel(TrackVersionCopy.accessibilityLabel(track.title, newMix: newMix, download: download) ?? track.title)
        toolTip = "\(track.title) — \(track.artist)"

        let isCurrent = group == .current
        let isHistory = group == .history
        alphaValue = isHistory || track.isUnavailableOffline ? 0.45 : 1
        card.layer?.backgroundColor = isCurrent
            ? NSColor.flaccyLabel.withAlphaComponent(0.1).cgColor
            : NSColor.clear.cgColor
        bars.isHidden = !isCurrent
        titleLabel.font = .systemFont(ofSize: titleSize, weight: isCurrent ? .semibold : .medium)
        bars.tint = MacColors.lossless

        let key = "\(track.albumTitle)\u{0}\(track.artist)"
        artworkKey = key
        artworkTrack = track
        if let cached = track.artwork
            ?? AlbumArtworkCache.shared.thumbnail(forAlbum: track.albumTitle, artist: track.artist) {
            artworkView.image = cached
            placeholder.isHidden = true
        } else {
            showPlaceholder(seed: "\(track.albumTitle)|\(track.artist)")
            AlbumArtworkCache.shared.loadThumbnail(forAlbum: track.albumTitle, artist: track.artist) { [weak self] image in
                guard let self, self.artworkKey == key, let image else { return }
                self.artworkView.image = image
                self.placeholder.isHidden = true
            }
        }
    }

    func setPlaying(_ playing: Bool) {
        bars.setPlaying(playing)
    }

    /// Asks the cache again for this row's cover after the person changed one,
    /// keeping the old picture up until the new one arrives.
    private func coverChanged(_ change: CoverChange) {
        guard let track = artworkTrack, let key = artworkKey, change.concerns(track.albumTitle) else { return }
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: track.albumTitle, artist: track.artist) { [weak self] image in
            guard let self, self.artworkKey == key else { return }
            if let image {
                self.artworkView.image = image
                self.placeholder.isHidden = true
            } else {
                self.showPlaceholder(seed: "\(track.albumTitle)|\(track.artist)")
            }
        }
    }

    private func showPlaceholder(seed: String) {
        artworkView.image = nil
        placeholder.isHidden = false
        let (base, second) = PlaceholderGradient.colors(seed: seed)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeholder.colors = [base.cgColor, second.cgColor]
        placeholder.startPoint = CGPoint(x: 0, y: 1)
        placeholder.endPoint = CGPoint(x: 1, y: 0)
        placeholder.frame = artworkContainer.bounds
        CATransaction.commit()
    }
}
