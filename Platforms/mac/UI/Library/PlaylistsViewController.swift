import AppKit
import FlaccyCore
import MidgarCore

/// Playlist list: single-cover rows, create/rename/delete via header
/// button and context menu, double-click to open the reorderable detail.
final class PlaylistsViewController: NSViewController {
    private weak var makePlaylistButton: NSView?

    @objc private func modelRegionDidChange() {
        makePlaylistButton?.isHidden = !FlaccyModelRegion.modelsAvailable
    }


    var onOpenPlaylist: ((PlaylistRecord) -> Void)?
    var onOpenSmartPlaylist: ((SmartPlaylistRecord) -> Void)?

    /// One row: an ordinary playlist (`record`) or a smart one (`smart`), whose songs are the ones its rules pick now.
    private struct Entry {
        let record: PlaylistRecord?
        let smart: SmartPlaylistRecord?
        let trackCount: Int
        let tracks: [Track]
        let hasCustomCover: Bool
        let totalDuration: TimeInterval
        var name: String { record?.name ?? smart?.name ?? "" }
        var createdAt: Date { record?.createdAt ?? smart?.createdAt ?? .distantPast }
    }

    private enum Row {
        case header(folder: PlaylistFolderRecord?, count: Int)
        case entry(Entry)

        /// What tells it from the list's other rows, whatever it is called.
        var name: String {
            switch self {
            case .header(let folder, _): "folder \(folder?.id ?? 0)"
            case .entry(let entry): entry.record?.id.map { "playlist \($0)" } ?? "smart \(entry.smart?.id ?? 0)"
            }
        }
    }

    private enum Column: String {
        case playlist, count, duration, created
    }

    private let scrollView = NSScrollView()
    private let tableView = SongsTableView()
    private let emptyStateView = NSStackView()
    private var allEntries: [Entry] = []
    private var folders: [PlaylistFolderRecord] = []
    private var rows: [Row] = []
    private var searchQuery = LibrarySearchState.query
    private var reloadGeneration = 0
    private var artworkObserver: ArtworkChangeObserver?
    private var searchDebounce: Task<Void, Never>?
    private var sortColumn: Column = .created
    private var sortAscending = false

    override func loadView() {
        view = NSView()

        tableView.style = .inset
        tableView.rowHeight = 64
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.onOpenRow = { [weak self] row in self?.openRow(row) }
        tableView.onDeleteRows = { [weak self] indexes in
            self?.confirmDeleteRows(indexes)
        }
        tableView.menuProvider = { [weak self] row in
            self?.contextMenu(forRow: row)
        }

        let columns: [(Column, String, CGFloat, CGFloat)] = [
            (.playlist, String(localized: "Playlist"), 320, 160),
            (.count, String(localized: "Songs"), 64, 48),
            (.duration, String(localized: "Time"), 80, 56),
            (.created, String(localized: "Added"), 130, 90),
        ]
        for (column, title, width, minWidth) in columns {
            let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.rawValue))
            tableColumn.title = title
            tableColumn.minWidth = minWidth
            tableColumn.sortDescriptorPrototype = NSSortDescriptor(key: column.rawValue, ascending: true)
            tableColumn.width = max(width, tableColumn.headingWidth)
            tableView.addTableColumn(tableColumn)
        }
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        tableView.autosaveName = "flaccy.mac.playlistsTable"
        tableView.autosaveTableColumns = true
        tableView.sortDescriptors = [NSSortDescriptor(key: sortColumn.rawValue, ascending: sortAscending)]

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.automaticallyAdjustsContentInsets = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: String(localized: "Playlists"))
        title.font = .systemFont(ofSize: 20, weight: .bold)

        let newButton = GlassCapsuleButton(title: String(localized: "New Playlist"), symbolName: "plus")
        newButton.onClick = { [weak self] in
            PlaylistActions.promptForNewPlaylist(adding: [], in: self?.view.window)
        }

        let newFolderButton = GlassCapsuleButton(title: String(localized: "New Folder"), symbolName: "folder.badge.plus")
        newFolderButton.onClick = { [weak self] in
            PlaylistActions.promptForNewFolder(in: self?.view.window)
        }

        let makeButton = GlassCapsuleButton(title: PlaylistMakerCopy.title, symbolName: "sparkles")
        makeButton.onClick = { [weak self] in
            self?.presentAsSheet(MacPlaylistMakerViewController())
        }
        makeButton.isHidden = !FlaccyModelRegion.modelsAvailable
        makePlaylistButton = makeButton

        let smartButton = GlassCapsuleButton(title: SmartPlaylistCopy.newSmartPlaylist, symbolName: "gearshape")
        smartButton.onClick = { [weak self] in
            MacSmartPlaylistEditor.present(in: self?.view.window) { id in
                guard let record = try? DatabaseManager.shared.fetchSmartPlaylist(id: id) else { return }
                self?.onOpenSmartPlaylist?(record)
            }
        }

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let actions = MacLiquidGlass.buttonGroup([makeButton, smartButton, newFolderButton, newButton])
        let header = NSStackView(views: [title, spacer, actions])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(header)
        view.addSubview(scrollView)

        buildEmptyState()
        view.addSubview(emptyStateView)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),

            scrollView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            emptyStateView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyStateView.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -48),
            emptyStateView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    /// The first column takes what the others leave, so none of them ends up past the page's edge.
    override func viewDidLayout() {
        super.viewDidLayout()
        tableView.sizeToFit()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(
            self, selector: #selector(reload), name: .flaccyPlaylistsDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(reload), name: SmartPlaylistLibrary.didChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(reload), name: Library.didUpdateNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(searchQueryChanged(_:)), name: .flaccySearchQueryChanged, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(modelRegionDidChange), name: FlaccyModelRegion.didChangeNotification, object: nil
        )
        artworkObserver = ArtworkChangeObserver { [weak self] in self?.coverChanged($0) }
        reload()
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(self)
        searchDebounce?.cancel()
    }

    /// Reads the playlists again when one of them was given a picture or lost
    /// it; the covers of its albums are followed by its mosaic.
    private func coverChanged(_ change: CoverChange) {
        let ids = allEntries.compactMap(\.record?.id)
        guard ids.contains(where: { change.concerns(PlaylistCover.title(forPlaylist: $0)) }) else { return }
        reload()
    }

    /// The library-path join and per-playlist track fetches run off the main
    /// actor (the fetch contends with background sync writes on the database
    /// queue); a generation token drops stale results.
    @objc private func reload() {
        reloadGeneration += 1
        let generation = reloadGeneration
        let allTracks = Library.shared.allTracks
        let query = searchQuery
        Task.detached(priority: .userInitiated) { [weak self] in
            let fetched = Self.fetchEntries(allTracks: allTracks, searchQuery: query)
            await MainActor.run { [weak self] in
                guard let self, self.reloadGeneration == generation else { return }
                self.allEntries = fetched.entries
                self.folders = fetched.folders
                self.showRows()
                self.emptyStateView.isHidden = !self.allEntries.isEmpty || !self.folders.isEmpty || !query.isEmpty
                MidgarLog.debug("Playlists list showing \(self.allEntries.count) playlists in \(self.folders.count) folders", category: .ui)
            }
        }
    }

    nonisolated private static func fetchEntries(
        allTracks: [Track], searchQuery: String
    ) -> (entries: [Entry], folders: [PlaylistFolderRecord]) {
        let tracksByPath = Dictionary(
            allTracks.map { (LibraryPathResolver.relativePath(for: $0.fileURL), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let folders = (try? DatabaseManager.shared.fetchAllFolders()) ?? []
        do {
            let records = try DatabaseManager.shared.fetchAllPlaylists()
            let withCovers = (try? DatabaseManager.shared.playlistIdsWithCovers()) ?? []
            let query = LibrarySearch.Query(searchQuery)
            let playlists: [Entry] = try records.compactMap { record in
                guard let id = record.id else { return nil }
                guard query.matches(fields: [record.name]) else { return nil }
                let playlistTracks = try DatabaseManager.shared.fetchPlaylistTracks(playlistId: id)
                let resolved = playlistTracks.compactMap { tracksByPath[canonicalSyncPath($0.trackFileURL)] }
                return Entry(
                    record: record, smart: nil, trackCount: playlistTracks.count, tracks: resolved,
                    hasCustomCover: withCovers.contains(id), totalDuration: resolved.reduce(0) { $0 + $1.duration }
                )
            }
            return (try smartEntries(tracksByPath: tracksByPath, query: query) + playlists, folders)
        } catch {
            MidgarLog.error("Playlist fetch failed: \(error.localizedDescription)", category: .database)
            return ([], folders)
        }
    }

    /// The smart playlists matching `query`, each with the songs its rules pick now.
    nonisolated private static func smartEntries(tracksByPath: [String: Track], query: LibrarySearch.Query) throws -> [Entry] {
        let records = try DatabaseManager.shared.fetchSmartPlaylists().filter { query.matches(fields: [$0.name]) }
        guard !records.isEmpty else { return [] }
        let summaries = try DatabaseManager.shared.smartPlaylistSummaries()
        return records.compactMap { record in
            guard let id = record.id else { return nil }
            let songs = summaries[id] ?? SmartPlaylistSongs(fileURLs: [], seconds: 0)
            let tracks = songs.fileURLs.prefix(200).compactMap { tracksByPath[$0] }
            return Entry(
                record: nil, smart: record, trackCount: songs.fileURLs.count, tracks: tracks,
                hasCustomCover: false, totalDuration: songs.seconds
            )
        }
    }

    @objc private func searchQueryChanged(_ notification: Notification) {
        searchQuery = notification.userInfo?[LibraryNavigator.Key.query] as? String ?? ""
        searchDebounce?.cancel()
        searchDebounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            self?.reload()
        }
    }

    private func sortedEntries(_ entries: [Entry]) -> [Entry] {
        let ascending = sortAscending
        func by<V: Comparable>(_ key: (Entry) -> V) -> [Entry] {
            entries.sorted {
                let a = key($0), b = key($1)
                if a == b { return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                return ascending ? a < b : a > b
            }
        }
        switch sortColumn {
        case .playlist:
            return entries.sorted {
                let cmp = $0.name.localizedCaseInsensitiveCompare($1.name)
                return ascending ? cmp == .orderedAscending : cmp == .orderedDescending
            }
        case .count: return by { $0.trackCount }
        case .duration: return by { $0.totalDuration }
        case .created: return by { $0.createdAt }
        }
    }

    private func showRows() {
        let before = rows.map(\.name)
        rebuildRows()
        tableView.reloadData(keepingSelectionFrom: before, to: rows.map(\.name))
    }

    private func rebuildRows() {
        let folderModels = folders.compactMap { folder -> PlaylistFolders.Folder? in
            guard let id = folder.id else { return nil }
            return PlaylistFolders.Folder(id: id, name: folder.name, position: folder.position, createdAt: folder.createdAt)
        }
        let smartEntries = allEntries.filter { $0.smart != nil }
        let playlistEntries = allEntries.filter { $0.record != nil }
        let smartByID = Dictionary(
            uniqueKeysWithValues: smartEntries.compactMap { entry in entry.smart?.id.map { ($0, entry) } }
        )
        let playlistByID = Dictionary(
            uniqueKeysWithValues: playlistEntries.compactMap { entry in entry.record?.id.map { ($0, entry) } }
        )
        let groups = PlaylistFolders.groups(
            folders: folderModels,
            playlists: playlistEntries.compactMap { entry in
                guard let record = entry.record, let id = record.id else { return nil }
                return PlaylistFolders.Playlist(id: id, folderId: record.folderId, createdAt: record.createdAt)
            },
            smartPlaylistIds: smartEntries.compactMap { $0.smart?.id }
        )
        var built: [Row] = []
        let showsRootHeader = !folders.isEmpty
        for group in groups {
            if let folder = group.folder {
                let record = folders.first { $0.id == folder.id }
                let sorted = sortedEntries(group.playlistIds.compactMap { playlistByID[$0] })
                built.append(.header(folder: record, count: sorted.count))
                built.append(contentsOf: sorted.map(Row.entry))
            } else {
                let smartSorted = sortedEntries(group.smartPlaylistIds.compactMap { smartByID[$0] })
                let unfiledSorted = sortedEntries(group.playlistIds.compactMap { playlistByID[$0] })
                let rootEntries = smartSorted + unfiledSorted
                if showsRootHeader {
                    built.append(.header(folder: nil, count: rootEntries.count))
                }
                built.append(contentsOf: rootEntries.map(Row.entry))
            }
        }
        rows = built
    }

    private func openRow(_ row: Int) {
        guard rows.indices.contains(row), case .entry(let entry) = rows[row] else { return }
        open(entry)
    }

    private func open(_ entry: Entry) {
        if let record = entry.record {
            onOpenPlaylist?(record)
        } else if let smart = entry.smart {
            onOpenSmartPlaylist?(smart)
        }
    }

    private func confirmDeleteRows(_ indexes: IndexSet) {
        let chosen = indexes.compactMap { index -> Entry? in
            guard index < rows.count, case .entry(let entry) = rows[index] else { return nil }
            return entry
        }
        if chosen.count == 1, let smart = chosen[0].smart, let id = smart.id {
            MacSmartPlaylistActions.confirmDelete(id: id, name: smart.name, in: view.window)
            return
        }
        let records = chosen.compactMap(\.record)
        guard !records.isEmpty else { return }
        if records.count == 1 {
            confirmDelete(records[0])
        } else {
            confirmDeleteMultiple(records)
        }
    }

    private func confirmDeleteMultiple(_ records: [PlaylistRecord]) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Delete \(records.count) playlists?")
        alert.informativeText = String(localized: "The playlists are removed; your music files are not touched.")
        alert.addButton(withTitle: String(localized: "Delete"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            var failed: [String] = []
            for record in records {
                guard let id = record.id else { continue }
                do {
                    try DatabaseManager.shared.deletePlaylist(id: id)
                } catch {
                    MidgarLog.error("Playlist delete failed: \(error.localizedDescription)", category: .database)
                    failed.append(record.name)
                }
            }
            MidgarLog.info("Deleted \(records.count - failed.count) playlists", category: .database)
            if let first = failed.first { MacToast.show(PlaylistCopy.writeFailed(first), style: .error, in: window) }
            NotificationCenter.default.post(name: .flaccyPlaylistsDidChange, object: nil)
        }
    }

    private func contextMenu(forRow row: Int) -> NSMenu? {
        guard row >= 0, row < rows.count else { return nil }
        if case .header(let folder, _) = rows[row] {
            let menu = NSMenu()
            if let folder, let id = folder.id {
                menu.addItem(ClosureMenuItem(title: String(localized: "New Playlist"), systemImage: "plus") { [weak self] in
                    PlaylistActions.promptForNewPlaylist(adding: [], folderId: id, in: self?.view.window)
                })
                menu.addItem(ClosureMenuItem(title: String(localized: "Rename Folder"), systemImage: "pencil") { [weak self] in
                    self?.promptRenameFolder(folder)
                })
                menu.addItem(ClosureMenuItem(title: String(localized: "Delete Folder…"), systemImage: "trash") { [weak self] in
                    self?.confirmDeleteFolder(folder)
                })
            } else {
                menu.addItem(ClosureMenuItem(title: String(localized: "New Playlist"), systemImage: "plus") { [weak self] in
                    PlaylistActions.promptForNewPlaylist(adding: [], in: self?.view.window)
                })
                menu.addItem(ClosureMenuItem(title: PlaylistImportCopy.menuTitle, systemImage: "square.and.arrow.down") { [weak self] in
                    MacPlaylistImport.choose(in: self?.view.window)
                })
            }
            return menu
        }
        guard case .entry(let entry) = rows[row] else { return nil }
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        let menu = NSMenu()
        if let smart = entry.smart, let id = smart.id {
            MacSmartPlaylistActions.menuItems(id: id, name: smart.name, window: view.window) { [weak self] in
                self?.onOpenSmartPlaylist?(smart)
            }.forEach(menu.addItem)
            return menu
        }
        guard let record = entry.record else { return nil }
        menu.addItem(ClosureMenuItem(title: String(localized: "Open"), systemImage: "music.note.list") { [weak self] in
            self?.onOpenPlaylist?(record)
        })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: String(localized: "Play"), systemImage: "play.fill") {
            guard !entry.tracks.isEmpty else { return }
            AudioPlayer.shared.play(entry.tracks, startingAt: 0, context: record.playbackContext)
        })
        menu.addItem(ClosureMenuItem(title: String(localized: "Shuffle"), systemImage: "shuffle") {
            guard !entry.tracks.isEmpty else { return }
            AudioPlayer.shared.play(entry.tracks.shuffled(), startingAt: 0, context: record.playbackContext)
        })
        menu.addItem(ClosureMenuItem(title: String(localized: "Play Next"), systemImage: "text.line.first.and.arrowtriangle.forward") { [weak self] in
            guard !entry.tracks.isEmpty else { return }
            for track in entry.tracks.reversed() { AudioPlayer.shared.insertNext(track) }
            MacToast.show(String(localized: "Playing next"), style: .success, in: self?.view.window)
        })
        menu.addItem(ClosureMenuItem(title: String(localized: "Add to Queue"), systemImage: "text.append") { [weak self] in
            guard !entry.tracks.isEmpty else { return }
            for track in entry.tracks { AudioPlayer.shared.addToQueue(track) }
            MacToast.show(String(localized: "Added to queue"), style: .success, in: self?.view.window)
        })
        if let download = MacRemoteDownloadActions.menuItem(for: entry.tracks, window: view.window) {
            menu.addItem(.separator())
            menu.addItem(download)
        }
        menu.addItem(.separator())
        MacArtworkEditor.coverMenuItems(for: record, tracks: entry.tracks, window: view.window)
            .forEach(menu.addItem)
        menu.addItem(PlaylistActions.moveToFolderMenuItem(for: record, in: view.window))
        menu.addItem(ClosureMenuItem(title: String(localized: "Rename…"), systemImage: "pencil") { [weak self] in
            self?.promptRename(record)
        })
        menu.addItem(ClosureMenuItem(title: PlaylistCopy.duplicate, systemImage: "plus.square.on.square") { [weak self] in
            PlaylistActions.duplicate(record, in: self?.view.window)
        })
        menu.addItem(ClosureMenuItem(title: String(localized: "Delete…"), systemImage: "trash") { [weak self] in
            self?.confirmDelete(record)
        })
        return menu
    }

    private func promptRename(_ record: PlaylistRecord) {
        guard let id = record.id, let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Rename Playlist")
        alert.addButton(withTitle: String(localized: "Rename"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = record.name
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name != record.name else { return }
            Self.rename(playlistId: id, from: record.name, to: name, in: window)
        }
    }

    static func rename(playlistId: Int64, from oldName: String, to newName: String, in window: NSWindow?) {
        do {
            try DatabaseManager.shared.renamePlaylist(id: playlistId, name: newName)
            MidgarLog.info("Playlist \(oldName) renamed to \(newName)", category: .database)
            NotificationCenter.default.post(name: .flaccyPlaylistsDidChange, object: nil)
        } catch {
            MidgarLog.error("Playlist rename failed: \(error.localizedDescription)", category: .database)
            MacToast.show(String(localized: "Couldn't rename \u{201C}\(oldName)\u{201D} — the library database couldn't be written. Check free disk space and try again."), style: .error, in: window)
        }
    }

    private func confirmDelete(_ record: PlaylistRecord) {
        guard let id = record.id, let window = view.window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Delete \u{201C}\(record.name)\u{201D}?")
        alert.informativeText = String(localized: "The playlist is removed; your music files are not touched.")
        alert.addButton(withTitle: String(localized: "Delete"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            do {
                try DatabaseManager.shared.deletePlaylist(id: id)
                MidgarLog.info("Playlist deleted: \(record.name)", category: .database)
                NotificationCenter.default.post(name: .flaccyPlaylistsDidChange, object: nil)
            } catch {
                MidgarLog.error("Playlist delete failed: \(error.localizedDescription)", category: .database)
                MacToast.show(String(localized: "Couldn't delete \u{201C}\(record.name)\u{201D} — the library database couldn't be written. Check free disk space and try again."), style: .error, in: window)
            }
        }
    }

    private func promptRenameFolder(_ folder: PlaylistFolderRecord) {
        guard let id = folder.id, let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Rename Folder")
        alert.addButton(withTitle: String(localized: "Rename"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = folder.name
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name != folder.name else { return }
            do {
                try DatabaseManager.shared.renameFolder(id: id, name: name)
                MidgarLog.info("Playlist folder renamed", category: .database)
                NotificationCenter.default.post(name: .flaccyPlaylistsDidChange, object: nil)
            } catch {
                MidgarLog.error("Playlist folder rename failed: \(error.localizedDescription)", category: .database)
                MacToast.show(PlaylistCopy.writeFailed(folder.name), style: .error, in: self?.view.window)
            }
        }
    }

    private func confirmDeleteFolder(_ folder: PlaylistFolderRecord) {
        guard let id = folder.id, let window = view.window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Delete \u{201C}\(folder.name)\u{201D}?")
        alert.informativeText = String(localized: "The folder is removed; its playlists are kept.")
        alert.addButton(withTitle: String(localized: "Delete"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            do {
                try DatabaseManager.shared.deleteFolder(id: id)
                MidgarLog.info("Playlist folder deleted", category: .database)
                NotificationCenter.default.post(name: .flaccyPlaylistsDidChange, object: nil)
            } catch {
                MidgarLog.error("Playlist folder delete failed: \(error.localizedDescription)", category: .database)
                MacToast.show(PlaylistCopy.writeFailed(folder.name), style: .error, in: self?.view.window)
            }
        }
    }

    private func buildEmptyState() {
        let icon = NSImageView(image: NSImage(
            systemSymbolName: "music.note.list", accessibilityDescription: nil
        ) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 44, weight: .light)
        icon.contentTintColor = .flaccyTertiaryLabel
        let title = NSTextField(labelWithString: String(localized: "No Playlists Yet"))
        title.font = .systemFont(ofSize: 20, weight: .semibold)
        title.alignment = .center
        title.wrap(atMost: 3)
        let subtitle = NSTextField(labelWithString: String(localized: "Create one here, or right-click any song and choose Add to Playlist."))
        subtitle.font = .systemFont(ofSize: 13)
        subtitle.textColor = .secondaryLabelColor
        subtitle.alignment = .center
        subtitle.wrap(atMost: 5)
        let importButton = GlassCapsuleButton(title: PlaylistImportCopy.menuTitle, symbolName: "square.and.arrow.down")
        importButton.onClick = { [weak self] in
            MacPlaylistImport.choose(in: self?.view.window)
        }
        emptyStateView.setViews([icon, title, subtitle, importButton], in: .center)
        emptyStateView.orientation = .vertical
        emptyStateView.spacing = 10
        emptyStateView.setCustomSpacing(18, after: subtitle)
        emptyStateView.alignment = .centerX
        emptyStateView.translatesAutoresizingMaskIntoConstraints = false
        emptyStateView.isHidden = true
    }
}

extension PlaylistsViewController: NSTableViewDataSource {

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard let descriptor = tableView.sortDescriptors.first,
              let key = descriptor.key,
              let column = Column(rawValue: key) else { return }
        sortColumn = column
        sortAscending = descriptor.ascending
        showRows()
    }
}

extension PlaylistsViewController: NSTableViewDelegate {

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        guard row < rows.count else { return false }
        if case .header = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        guard row >= 0, row < rows.count else { return false }
        if case .entry = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard row < rows.count else { return tableView.rowHeight }
        if case .header = rows[row] { return 30 }
        return tableView.rowHeight
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < rows.count else { return nil }
        if case .header(let folder, let count) = rows[row] {
            if let tableColumn, tableColumn != tableView.tableColumns.first { return nil }
            let cellID = NSUserInterfaceItemIdentifier("playlistFolderHeaderCell")
            let cell = tableView.makeView(withIdentifier: cellID, owner: self) as? PlaylistFolderHeaderCellView
                ?? PlaylistFolderHeaderCellView(identifier: cellID)
            cell.configure(
                name: folder?.name ?? String(localized: "Unfiled"),
                count: count,
                isRoot: folder == nil
            )
            return cell
        }
        guard case .entry(let entry) = rows[row],
              let identifier = tableColumn?.identifier,
              let column = Column(rawValue: identifier.rawValue) else { return nil }

        if column == .playlist {
            let cellID = NSUserInterfaceItemIdentifier("playlistCell")
            let cell = tableView.makeView(withIdentifier: cellID, owner: self) as? PlaylistCellView
                ?? PlaylistCellView(identifier: cellID)
            cell.configure(
                name: entry.name, trackCount: entry.trackCount, tracks: entry.tracks,
                playlistId: entry.record?.id, hasCustomCover: entry.hasCustomCover, smart: entry.smart != nil
            )
            if let record = entry.record {
                cell.onPictureDrop = { [weak self] input in
                    MacArtworkEditor.present(
                        forPlaylist: record, tracks: entry.tracks, initial: input, from: self?.view.window
                    )
                }
            } else {
                cell.onPictureDrop = nil
            }
            return cell
        }

        let cellID = NSUserInterfaceItemIdentifier("plTextCell.\(column.rawValue)")
        let cell = tableView.makeView(withIdentifier: cellID, owner: self) as? TextCellView
            ?? TextCellView(identifier: cellID)
        cell.isDimmed = true
        switch column {
        case .count: cell.text = entry.trackCount.formatted()
        case .duration: cell.text = PlaybackFormat.duration(entry.totalDuration)
        case .created: cell.text = Self.dateFormatter.string(from: entry.createdAt)
        case .playlist: cell.text = ""
        }
        return cell
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()
}

final class PlaylistFolderHeaderCellView: NSTableCellView {

    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        iconView.symbolConfiguration = .init(pointSize: 12, weight: .semibold)
        iconView.contentTintColor = .secondaryLabelColor
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        nameLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        nameLabel.textColor = .secondaryLabelColor
        nameLabel.lineBreakMode = .byTruncatingTail

        countLabel.font = .systemFont(ofSize: 12, weight: .regular)
        countLabel.textColor = .secondaryLabelColor
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = NSStackView(views: [iconView, nameLabel, countLabel])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(name: String, count: Int, isRoot: Bool) {
        iconView.image = MacSymbolImage.image(isRoot ? "tray" : "folder", accessibilityDescription: name)
        nameLabel.stringValue = name
        nameLabel.toolTip = name
        countLabel.stringValue = count == 1
            ? String(localized: "1 playlist")
            : String(localized: "\(count) playlists")
    }
}

final class PlaylistCellView: NSTableCellView {

    private static let coverSide: CGFloat = 40

    private let mosaic = MosaicArtworkView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        mosaic.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingTail
        countLabel.font = .systemFont(ofSize: 12)
        countLabel.textColor = .secondaryLabelColor
        countLabel.wrap(atMost: 2)

        let labels = NSStackView(views: [nameLabel, countLabel])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        labels.translatesAutoresizingMaskIntoConstraints = false

        addSubview(mosaic)
        addSubview(labels)
        NSLayoutConstraint.activate([
            mosaic.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            mosaic.centerYAnchor.constraint(equalTo: centerYAnchor),
            mosaic.widthAnchor.constraint(equalToConstant: Self.coverSide),
            mosaic.heightAnchor.constraint(equalToConstant: Self.coverSide),

            labels.leadingAnchor.constraint(equalTo: mosaic.trailingAnchor, constant: 12),
            labels.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            labels.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var onPictureDrop: ((ArtworkInput) -> Void)? {
        get { mosaic.onPictureDrop }
        set { mosaic.onPictureDrop = newValue }
    }

    func configure(name: String, trackCount: Int, tracks: [Track], playlistId: Int64?, hasCustomCover: Bool, smart: Bool = false) {
        nameLabel.stringValue = name
        nameLabel.toolTip = name
        let songs = String(localized: "\(trackCount) songs")
        countLabel.stringValue = smart ? String(localized: "Smart · \(songs)") : songs
        if let playlistId {
            mosaic.configure(
                playlistId: playlistId, tracks: tracks, fallbackSeed: name,
                hasCustomCover: hasCustomCover, singleCover: true
            )
        } else {
            mosaic.configure(with: tracks, fallbackSeed: name, singleCover: true)
        }
    }
}
