import AppKit
import FlaccyCore
import FlaccyEngine
import MidgarCore

/// Get Info on the Mac: a sheet over the window with a song's or an album's details in a form, what Flaccy knows
/// about the file underneath, Revert when something was set by hand, Cancel and Save. Return saves once something
/// changed and nothing is wrong; Escape cancels and asks first when there are unsaved changes.
final class MacTrackInfoViewController: NSViewController, NSTextFieldDelegate {

    private var session: TrackInfoService.Session
    private let isAlbum: Bool
    private weak var presentingWindow: NSWindow?
    private var fields: [TrackInfoField: NSTextField] = [:]
    private let yearField = NSTextField()
    private let genreField = NSTextField()
    private let startField = NSTextField()
    private let stopField = NSTextField()
    private let problemLabel = NSTextField(wrappingLabelWithString: "")
    private let saveButton = NSButton()
    private let cancelButton = NSButton()
    private let revertButton = NSButton()
    private let factsGrid = NSGridView()
    private var isSaving = false

    private init(session: TrackInfoService.Session, isAlbum: Bool, window: NSWindow?) {
        self.session = session
        self.isAlbum = isAlbum
        presentingWindow = window
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Opens Get Info for `tracks` as a sheet on `window` (the key window when nil). `album` edits the whole album.
    static func present(tracks: [Track], album: Album? = nil, in window: NSWindow? = nil) {
        let host = window ?? NSApp.keyWindow ?? NSApp.mainWindow
        Task { @MainActor in
            do {
                let session = try await TrackInfoService.open(tracks: tracks, album: album)
                let controller = MacTrackInfoViewController(session: session, isAlbum: album != nil, window: host)
                guard let presenter = host?.contentViewController else { return }
                presenter.presentAsSheet(controller)
            } catch {
                MidgarLog.error("Get Info could not open: \(error.localizedDescription)", category: .content)
                MacToast.show(TrackInfoCopy.openFailed(error.localizedDescription), style: .error, in: host)
            }
        }
    }

    /// Get Info for the song playing now, for the Song menu's ⌘I.
    static func presentForPlayingSong() {
        guard let track = AudioPlayer.shared.currentTrack else { return }
        present(tracks: [track])
    }

    override func loadView() {
        let root = NSView()
        view = root

        let form = NSGridView()
        form.rowSpacing = 8
        form.columnSpacing = 10
        let shown = session.form.shownFields
        for field in [TrackInfoField.title, .artist, .albumTitle, .albumArtist] where shown.contains(field) {
            form.addRow(with: [caption(for: field), makeField(for: field)])
        }
        let numbersCaption = caption(shown.contains(.trackNumber) ? TrackInfoCopy.track : TrackInfoCopy.disc)
        form.addRow(with: [numbersCaption, numbersRow(shown: shown)])
        configure(yearField, value: session.form.year, placeholder: TrackInfoCopy.none, identifier: "trackInfo.year")
        configure(genreField, value: session.form.genre, placeholder: TrackInfoCopy.none, identifier: "trackInfo.genre")
        yearField.widthAnchor.constraint(equalToConstant: 80).isActive = true
        form.addRow(with: [caption(TrackInfoCopy.year), yearField])
        form.addRow(with: [caption(TrackInfoCopy.genre), genreField])
        if session.form.isSingleSong {
            form.addRow(with: [caption(TrackInfoCopy.start), timesRow()])
        }
        form.column(at: 0).xPlacement = .trailing
        form.rowAlignment = .firstBaseline

        let anyMixed = session.form.hasMixedField
        let albumNote = note(anyMixed ? TrackInfoCopy.mixedFooter + " " + TrackInfoCopy.albumFooter : TrackInfoCopy.albumFooter)

        problemLabel.font = .systemFont(ofSize: 11)
        problemLabel.textColor = .systemRed
        problemLabel.isHidden = true

        var column: [NSView] = [makeHeader(), form, albumNote]
        if session.form.isSingleSong {
            let playbackNote = note(TrackInfoCopy.playbackFooter)
            column.append(playbackNote)
            playbackNote.widthAnchor.constraint(equalToConstant: 420).isActive = true
        }
        column.append(problemLabel)
        if session.form.isSingleSong {
            factsGrid.rowSpacing = 4
            factsGrid.columnSpacing = 10
            let separator = NSBox()
            separator.boxType = .separator
            column += [separator, factsGrid]
        }
        if !session.editedFields.isEmpty {
            column.append(note(TrackInfoCopy.editedFooter))
        }
        column.append(makeButtons())

        let stack = NSStackView(views: column)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            root.widthAnchor.constraint(equalToConstant: 460),
            form.widthAnchor.constraint(equalTo: stack.widthAnchor),
            albumNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
            problemLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        for view in column where view is NSBox || view === factsGrid {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        loadFacts()
        formChanged()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.title = TrackInfoCopy.sheetTitle(songs: session.snapshots.count, isAlbum: isAlbum)
        let first = [TrackInfoField.title, .artist].compactMap { fields[$0] }.first
        view.window?.makeFirstResponder(first)
    }

    private func makeHeader() -> NSView {
        let artwork = NSImageView()
        artwork.imageScaling = .scaleProportionallyUpOrDown
        artwork.wantsLayer = true
        artwork.layer?.cornerRadius = 8
        artwork.layer?.cornerCurve = .continuous
        artwork.layer?.masksToBounds = true
        artwork.layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        if let first = session.tracks.first {
            let albumTitle = session.album?.title ?? first.albumTitle
            let artist = session.album?.artist ?? first.artist
            artwork.image = first.artwork ?? AlbumArtworkCache.shared.thumbnail(forAlbum: albumTitle, artist: artist)
            if artwork.image == nil {
                AlbumArtworkCache.shared.loadArtwork(forAlbum: albumTitle, artist: artist) { [weak artwork] image in
                    artwork?.image = image
                }
            }
        }
        let title = NSTextField(labelWithString: "")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        let subtitle = NSTextField(labelWithString: "")
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        subtitle.lineBreakMode = .byTruncatingTail
        if session.form.isSingleSong, let snapshot = session.snapshots.first {
            title.stringValue = snapshot.values.title
            subtitle.stringValue = [snapshot.values.artist, snapshot.values.albumTitle]
                .filter { !$0.isEmpty }.joined(separator: " \u{2014} ")
        } else {
            title.stringValue = session.album?.title ?? session.form.albumTitle
            subtitle.stringValue = String(localized: "\(session.snapshots.count) songs")
        }
        let labels = NSStackView(views: [title, subtitle])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        let row = NSStackView(views: [artwork, labels])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        NSLayoutConstraint.activate([
            artwork.widthAnchor.constraint(equalToConstant: 56),
            artwork.heightAnchor.constraint(equalToConstant: 56),
        ])
        return row
    }

    private func numbersRow(shown: TrackInfoField) -> NSView {
        var views: [NSView] = []
        if shown.contains(.trackNumber) {
            let track = makeField(for: .trackNumber)
            track.widthAnchor.constraint(equalToConstant: 80).isActive = true
            views += [track, caption(TrackInfoCopy.disc)]
        }
        let disc = makeField(for: .discNumber)
        disc.widthAnchor.constraint(equalToConstant: 150).isActive = true
        views.append(disc)
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.spacing = 8
        return row
    }

    /// The start and stop fields side by side, with the song's length as the stop's placeholder.
    private func timesRow() -> NSView {
        let form = session.form
        configure(startField, value: form.startTime, placeholder: SongTimes.label(ms: 0), identifier: "trackInfo.start")
        let end = form.durationMs > 0 ? SongTimes.label(ms: form.durationMs) : TrackInfoCopy.end
        configure(stopField, value: form.stopTime, placeholder: end, identifier: "trackInfo.stop")
        startField.widthAnchor.constraint(equalToConstant: 80).isActive = true
        stopField.widthAnchor.constraint(equalToConstant: 80).isActive = true
        let row = NSStackView(views: [startField, caption(TrackInfoCopy.stop), stopField])
        row.orientation = .horizontal
        row.spacing = 8
        return row
    }

    private func caption(for field: TrackInfoField) -> NSTextField {
        switch field {
        case .title: caption(TrackInfoCopy.title)
        case .artist: caption(TrackInfoCopy.artist)
        case .albumTitle: caption(TrackInfoCopy.album)
        case .albumArtist: caption(TrackInfoCopy.albumArtist)
        case .trackNumber: caption(TrackInfoCopy.track)
        default: caption(TrackInfoCopy.disc)
        }
    }

    private func caption(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13)
        label.textColor = .secondaryLabelColor
        label.alignment = .trailing
        return label
    }

    private func note(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        return label
    }

    private func makeField(for field: TrackInfoField) -> NSTextField {
        let textField = NSTextField()
        let form = session.form
        let value: String = switch field {
        case .title: form.title
        case .artist: form.artist
        case .albumTitle: form.albumTitle
        case .albumArtist: form.albumArtist
        case .trackNumber: form.trackNumber
        default: form.discNumber
        }
        let placeholder: String = if form.isMixed(field) {
            TrackInfoCopy.mixed
        } else {
            switch field {
            case .title, .artist: TrackInfoCopy.required
            case .discNumber: TrackInfoCopy.fromFolder
            default: TrackInfoCopy.none
            }
        }
        configure(textField, value: value, placeholder: placeholder, identifier: "trackInfo.\(field.rawValue)")
        fields[field] = textField
        return textField
    }

    private func configure(_ field: NSTextField, value: String, placeholder: String, identifier: String) {
        field.stringValue = value
        field.placeholderString = placeholder
        field.writeFromTheLeadingEdge()
        field.delegate = self
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.setAccessibilityIdentifier(identifier)
    }

    private func makeButtons() -> NSView {
        revertButton.title = TrackInfoCopy.revert
        revertButton.bezelStyle = .rounded
        revertButton.target = self
        revertButton.action = #selector(revertTapped)
        revertButton.isHidden = session.editedFields.isEmpty

        cancelButton.title = String(localized: "Cancel")
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.target = self
        cancelButton.action = #selector(cancelTapped)

        saveButton.title = TrackInfoCopy.save
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        saveButton.target = self
        saveButton.action = #selector(saveTapped)
        saveButton.setAccessibilityIdentifier("trackInfo.save")

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [revertButton, spacer, cancelButton, saveButton])
        row.orientation = .horizontal
        row.spacing = 8
        return row
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        if field === yearField {
            session.form.year = field.stringValue
        } else if field === genreField {
            session.form.genre = field.stringValue
        } else if field === startField {
            session.form.startTime = field.stringValue
        } else if field === stopField {
            session.form.stopTime = field.stringValue
        } else if let key = fields.first(where: { $0.value === field })?.key {
            switch key {
            case .title: session.form.title = field.stringValue
            case .artist: session.form.artist = field.stringValue
            case .albumTitle: session.form.albumTitle = field.stringValue
            case .albumArtist: session.form.albumArtist = field.stringValue
            case .trackNumber: session.form.trackNumber = field.stringValue
            default: session.form.discNumber = field.stringValue
            }
        }
        formChanged()
    }

    private func formChanged() {
        let form = session.form
        saveButton.isEnabled = form.canSave && !isSaving
        revertButton.isEnabled = !isSaving
        if let problem = form.problem {
            problemLabel.stringValue = TrackInfoCopy.problem(problem)
            problemLabel.isHidden = false
        } else {
            problemLabel.isHidden = true
        }
    }

    private func loadFacts() {
        guard session.form.isSingleSong, let track = session.tracks.first, let snapshot = session.snapshots.first else { return }
        var rows: [(String, String)] = []
        if let badge = track.qualityBadge { rows.append((TrackInfoCopy.format, badge)) }
        if track.duration > 0 {
            rows.append((TrackInfoCopy.length, Duration.seconds(track.duration).formatted(.time(pattern: .minuteSecond))))
        }
        showFacts(rows)
        let path = snapshot.fileURL
        let serverID = track.remoteSong?.serverID
        Task { @MainActor [weak self] in
            let details = await Task.detached { () -> (TrackRecord?, String?) in
                let db = DatabaseManager.shared
                let record = try? db.fetchTrack(byRelativePath: path)
                let server = serverID.flatMap { try? db.fetchRemoteServer(id: $0)?.name }
                return (record, server)
            }.value
            guard let self, let record = details.0 else { return }
            var more = rows
            if let size = record.fileSize ?? record.remoteSize, size > 0 {
                more.append((TrackInfoCopy.size, ByteCountFormatter.size(size)))
            }
            more.append((TrackInfoCopy.plays, record.playCount.formatted()))
            more.append((TrackInfoCopy.lastPlayed, record.lastPlayed?.formatted(date: .abbreviated, time: .shortened) ?? TrackInfoCopy.never))
            more.append((TrackInfoCopy.added, record.dateAdded.formatted(date: .abbreviated, time: .omitted)))
            more.append((TrackInfoCopy.location, details.1.map(TrackInfoCopy.onServer) ?? path))
            self.showFacts(more)
        }
    }

    private func showFacts(_ rows: [(String, String)]) {
        clearFacts()
        for (label, value) in rows {
            let caption = caption(label)
            caption.font = .systemFont(ofSize: 11)
            let text = NSTextField(wrappingLabelWithString: value)
            text.font = .systemFont(ofSize: 11)
            text.isSelectable = true
            text.lineBreakMode = .byCharWrapping
            factsGrid.addRow(with: [caption, text])
        }
        if factsGrid.numberOfColumns > 0 {
            factsGrid.column(at: 0).xPlacement = .trailing
        }
    }

    /// Empties the facts grid. `NSGridView.removeRow` leaves the row's views behind as subviews, so they are taken out
    /// first or a refreshed list draws over the old one.
    private func clearFacts() {
        for rowIndex in 0..<factsGrid.numberOfRows {
            for columnIndex in 0..<factsGrid.numberOfColumns {
                factsGrid.cell(atColumnIndex: columnIndex, rowIndex: rowIndex).contentView?.removeFromSuperview()
            }
        }
        while factsGrid.numberOfRows > 0 { factsGrid.removeRow(at: 0) }
    }

    /// Asks before typed changes go. Once they are on their way into the files there is nothing left to ask.
    @objc private func cancelTapped() {
        guard session.form.hasChanges, !isSaving else {
            dismiss(nil)
            return
        }
        let alert = NSAlert()
        alert.messageText = TrackInfoCopy.discardQuestion
        alert.addButton(withTitle: TrackInfoCopy.discard)
        alert.addButton(withTitle: TrackInfoCopy.keepEditing)
        alert.alertStyle = .warning
        guard let window = view.window else { return }
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.dismiss(nil) }
        }
    }

    @objc private func revertTapped() {
        let alert = NSAlert()
        let fromServer = session.tracks.allSatisfy { $0.remoteSong != nil }
        alert.messageText = fromServer ? TrackInfoCopy.revertServerQuestion : TrackInfoCopy.revertFileQuestion
        alert.informativeText = TrackInfoCopy.revertMessage
        alert.addButton(withTitle: TrackInfoCopy.revertButton)
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard let window = view.window else { return }
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            self.run(
                message: TrackInfoCopy.reverted, tagFailureMessage: TrackInfoCopy.revertTagFailures
            ) { try await TrackInfoService.revert($0) }
        }
    }

    @objc private func saveTapped() {
        view.window?.makeFirstResponder(nil)
        guard session.form.canSave, !isSaving else { return }
        run(message: TrackInfoCopy.saved, tagFailureMessage: TrackInfoCopy.saveTagFailures) {
            try await TrackInfoService.save($0)
        }
    }

    private func run(
        message: String, tagFailureMessage: @escaping ([TrackInfoService.TagWriteFailure]) -> String,
        _ action: @escaping (TrackInfoService.Session) async throws -> TrackInfoService.Outcome
    ) {
        isSaving = true
        formChanged()
        let session = self.session
        let window = presentingWindow
        Task { @MainActor in
            do {
                let outcome = try await action(session)
                if isOpen { dismiss(nil) }
                if outcome.tagFailures.isEmpty {
                    NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
                    MacToast.show(message, style: .success, in: window)
                } else {
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                    MacToast.show(tagFailureMessage(outcome.tagFailures), style: .error, in: window)
                }
            } catch {
                MidgarLog.error("Get Info save failed: \(error.localizedDescription)", category: .content)
                isSaving = false
                formChanged()
                let shown = isOpen ? view.window ?? window : window
                MacToast.show(TrackInfoCopy.saveFailed(error.localizedDescription), style: .error, in: shown)
            }
        }
    }

    /// Whether the sheet is still there: a person may close it while its changes are on their way into the files.
    private var isOpen: Bool { presentingViewController != nil }
}
