import FlaccyCore
import FlaccyEngine
import MidgarCore
import UIKit

/// Get Info on the iPhone and iPad: a song's or an album's details, editable in place, with what Flaccy knows
/// about the file underneath. Save is enabled once something changed and nothing is wrong; leaving with unsaved
/// changes asks first.
final class TrackInfoViewController: UITableViewController, UIAdaptivePresentationControllerDelegate {

    private enum Section: Int, CaseIterable {
        case song, numbers, album, playback, file, revert
    }

    private enum Row: Hashable {
        case field(TrackInfoField)
        case year
        case genre
        case start
        case stop
        case fact(String)
        case revert
    }

    private var session: TrackInfoService.Session
    private let isAlbum: Bool
    private let onSaved: (([Track]) -> Void)?
    private weak var host: UIViewController?
    private var sections: [(section: Section, rows: [Row])] = []
    private var fieldCells: [Row: FormFieldCell] = [:]
    private var facts: [(label: String, value: String)] = []
    private var saveButton: UIBarButtonItem!
    private var isSaving = false
    private let selection = UISelectionFeedbackGenerator()
    private let notification = UINotificationFeedbackGenerator()

    private init(session: TrackInfoService.Session, isAlbum: Bool, onSaved: (([Track]) -> Void)?) {
        self.session = session
        self.isAlbum = isAlbum
        self.onSaved = onSaved
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Opens Get Info for `tracks` over `host`. `album` makes it an album sheet, which edits every song of it.
    static func present(
        tracks: [Track], album: Album? = nil, from host: UIViewController, onSaved: (([Track]) -> Void)? = nil
    ) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task { @MainActor [weak host] in
            do {
                let session = try await TrackInfoService.open(tracks: tracks, album: album)
                guard let host else { return }
                let controller = TrackInfoViewController(session: session, isAlbum: album != nil, onSaved: onSaved)
                controller.host = host
                let navigation = UINavigationController(rootViewController: controller)
                navigation.modalPresentationStyle = .formSheet
                navigation.presentationController?.delegate = controller
                if let sheet = navigation.sheetPresentationController {
                    sheet.detents = [.large()]
                    sheet.prefersGrabberVisible = true
                }
                host.present(navigation, animated: true)
            } catch {
                MidgarLog.error("Get Info could not open: \(error.localizedDescription)", category: .content)
                guard let host else { return }
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                ToastView.show(TrackInfoCopy.openFailed(error.localizedDescription), in: host.view, style: .error)
            }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.setFittingTitle(TrackInfoCopy.sheetTitle(songs: session.snapshots.count, isAlbum: isAlbum))
        tableView.keyboardDismissMode = .interactive
        tableView.accessibilityIdentifier = "trackInfo.table"
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "Footer")
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.cancelTapped() }
        )
        saveButton = UIBarButtonItem(title: TrackInfoCopy.save, primaryAction: UIAction { [weak self] _ in self?.saveTapped() })
        saveButton.style = .done
        saveButton.accessibilityIdentifier = "trackInfo.save"
        navigationItem.rightBarButtonItem = saveButton
        buildSections()
        tableView.tableHeaderView = makeHeader()
        loadFacts()
        formChanged()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        sizeHeaderToFit()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        selection.prepare()
    }

    private func buildSections() {
        let shown = session.form.shownFields
        var song: [Row] = []
        for field in [TrackInfoField.title, .artist, .albumTitle, .albumArtist] where shown.contains(field) {
            song.append(.field(field))
        }
        var numbers: [Row] = []
        for field in [TrackInfoField.trackNumber, .discNumber] where shown.contains(field) {
            numbers.append(.field(field))
        }
        sections = [(.song, song), (.numbers, numbers), (.album, [.year, .genre])]
        let playback: [Row] = session.form.isSingleSong ? [.start, .stop] : []
        if session.form.isSingleSong {
            sections.append((.playback, playback))
            sections.append((.file, []))
        }
        if !session.editedFields.isEmpty {
            sections.append((.revert, [.revert]))
        }
        for row in song + numbers + [.year, .genre] + playback {
            fieldCells[row] = makeFieldCell(for: row)
        }
    }

    private func makeHeader() -> UIView {
        let header = UIView()
        let artwork = UIImageView()
        artwork.contentMode = .scaleAspectFill
        artwork.clipsToBounds = true
        artwork.layer.cornerRadius = 10
        artwork.layer.cornerCurve = .continuous
        artwork.backgroundColor = .flaccyTertiaryBackground
        artwork.accessibilityIgnoresInvertColors = true
        let first = session.tracks.first
        if let first {
            let albumTitle = session.album?.title ?? first.albumTitle
            let artist = session.album?.artist ?? first.artist
            artwork.image = first.artwork ?? AlbumArtworkCache.shared.thumbnail(forAlbum: albumTitle, artist: artist)
            if artwork.image == nil {
                AlbumArtworkCache.shared.loadArtwork(forAlbum: albumTitle, artist: artist) { [weak artwork] image in
                    artwork?.image = image
                }
            }
        }

        let titleLabel = UILabel()
        titleLabel.font = .scaled(.headline, size: 17, weight: .semibold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 2
        let subtitleLabel = UILabel()
        subtitleLabel.font = .scaled(.subheadline, size: 15, weight: .regular)
        subtitleLabel.textColor = .flaccySecondaryLabel
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.numberOfLines = 2
        if session.form.isSingleSong, let snapshot = session.snapshots.first {
            titleLabel.text = snapshot.values.title
            subtitleLabel.text = [snapshot.values.artist, snapshot.values.albumTitle].filter { !$0.isEmpty }.joined(separator: " \u{2014} ")
        } else {
            titleLabel.text = session.album?.title ?? session.form.albumTitle
            subtitleLabel.text = String(localized: "\(session.snapshots.count) songs")
        }

        let labels = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        labels.axis = .vertical
        labels.spacing = 2
        let row = UIStackView(arrangedSubviews: [artwork, labels])
        row.spacing = 14
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(row)
        NSLayoutConstraint.activate([
            artwork.widthAnchor.constraint(equalToConstant: 64),
            artwork.heightAnchor.constraint(equalToConstant: 64),
            row.leadingAnchor.constraint(equalTo: header.layoutMarginsGuide.leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: header.layoutMarginsGuide.trailingAnchor),
            row.topAnchor.constraint(equalTo: header.topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -4),
        ])
        header.isAccessibilityElement = true
        header.accessibilityLabel = [titleLabel.text, subtitleLabel.text].compactMap { $0 }.joined(separator: ", ")
        header.accessibilityTraits = .header
        return header
    }

    private func sizeHeaderToFit() {
        guard let header = tableView.tableHeaderView else { return }
        let width = tableView.bounds.width
        let height = header.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        ).height
        guard abs(header.frame.height - height) > 0.5 || abs(header.frame.width - width) > 0.5 else { return }
        header.frame = CGRect(x: 0, y: 0, width: width, height: height)
        tableView.tableHeaderView = header
    }

    private func makeFieldCell(for row: Row) -> FormFieldCell {
        let cell = FormFieldCell(style: .default, reuseIdentifier: nil)
        cell.reset()
        let form = session.form
        switch row {
        case .field(let field):
            cell.show(title: caption(for: field), value: text(for: field), placeholder: placeholder(for: field))
            cell.field.accessibilityIdentifier = "trackInfo.\(identifier(for: field))"
            switch field {
            case .trackNumber, .discNumber:
                cell.field.keyboardType = .numberPad
            case .title, .albumTitle:
                cell.field.autocapitalizationType = .words
            default:
                cell.field.autocapitalizationType = .words
                cell.field.autocorrectionType = .no
            }
            cell.onChange = { [weak self] text in self?.setText(text, for: field) }
        case .year:
            cell.show(title: TrackInfoCopy.year, value: form.year, placeholder: TrackInfoCopy.none)
            cell.field.keyboardType = .numberPad
            cell.field.accessibilityIdentifier = "trackInfo.year"
            cell.onChange = { [weak self] text in
                self?.session.form.year = text
                self?.formChanged()
            }
        case .genre:
            cell.show(title: TrackInfoCopy.genre, value: form.genre, placeholder: TrackInfoCopy.none)
            cell.field.autocapitalizationType = .words
            cell.field.accessibilityIdentifier = "trackInfo.genre"
            cell.onChange = { [weak self] text in
                self?.session.form.genre = text
                self?.formChanged()
            }
        case .start:
            cell.show(title: TrackInfoCopy.start, value: form.startTime, placeholder: SongTimes.label(ms: 0))
            cell.field.keyboardType = .numbersAndPunctuation
            cell.field.autocorrectionType = .no
            cell.field.accessibilityIdentifier = "trackInfo.start"
            cell.onChange = { [weak self] text in
                self?.session.form.startTime = text
                self?.formChanged()
            }
        case .stop:
            let end = form.durationMs > 0 ? SongTimes.label(ms: form.durationMs) : TrackInfoCopy.end
            cell.show(title: TrackInfoCopy.stop, value: form.stopTime, placeholder: end)
            cell.field.keyboardType = .numbersAndPunctuation
            cell.field.autocorrectionType = .no
            cell.field.accessibilityIdentifier = "trackInfo.stop"
            cell.onChange = { [weak self] text in
                self?.session.form.stopTime = text
                self?.formChanged()
            }
        case .fact, .revert:
            break
        }
        cell.onReturn = { [weak self] in self?.focus(after: row) }
        cell.field.addAction(UIAction { [weak self] _ in self?.selection.selectionChanged() }, for: .editingDidBegin)
        return cell
    }

    private func caption(for field: TrackInfoField) -> String {
        switch field {
        case .title: TrackInfoCopy.title
        case .artist: TrackInfoCopy.artist
        case .albumTitle: TrackInfoCopy.album
        case .albumArtist: TrackInfoCopy.albumArtist
        case .trackNumber: TrackInfoCopy.track
        default: TrackInfoCopy.disc
        }
    }

    private func identifier(for field: TrackInfoField) -> String {
        switch field {
        case .title: "title"
        case .artist: "artist"
        case .albumTitle: "album"
        case .albumArtist: "albumArtist"
        case .trackNumber: "track"
        default: "disc"
        }
    }

    private func text(for field: TrackInfoField) -> String {
        let form = session.form
        switch field {
        case .title: return form.title
        case .artist: return form.artist
        case .albumTitle: return form.albumTitle
        case .albumArtist: return form.albumArtist
        case .trackNumber: return form.trackNumber
        default: return form.discNumber
        }
    }

    private func placeholder(for field: TrackInfoField) -> String {
        if session.form.isMixed(field) { return TrackInfoCopy.mixed }
        switch field {
        case .title, .artist: return TrackInfoCopy.required
        case .discNumber: return TrackInfoCopy.fromFolder
        default: return TrackInfoCopy.none
        }
    }

    private func setText(_ text: String, for field: TrackInfoField) {
        switch field {
        case .title: session.form.title = text
        case .artist: session.form.artist = text
        case .albumTitle: session.form.albumTitle = text
        case .albumArtist: session.form.albumArtist = text
        case .trackNumber: session.form.trackNumber = text
        default: session.form.discNumber = text
        }
        formChanged()
    }

    private func focus(after row: Row) {
        let order = sections.flatMap(\.rows).filter { fieldCells[$0] != nil }
        guard let index = order.firstIndex(of: row), index + 1 < order.count,
              let next = fieldCells[order[index + 1]]
        else { return }
        next.field.becomeFirstResponder()
    }

    private func formChanged() {
        let form = session.form
        saveButton.isEnabled = form.canSave && !isSaving
        isModalInPresentation = form.hasChanges && !isSaving
        refreshFooters()
    }

    private func refreshFooters() {
        UIView.performWithoutAnimation {
            tableView.beginUpdates()
            for (index, _) in sections.enumerated() {
                guard let footer = tableView.footerView(forSection: index) else { continue }
                footer.contentConfiguration = footerContent(for: index)
            }
            tableView.endUpdates()
        }
    }

    private func footerText(for index: Int) -> (text: String, isProblem: Bool)? {
        let form = session.form
        switch sections[index].section {
        case .song:
            if let problem = form.problem, [.missingTitle, .missingArtist, .missingAlbum].contains(problem) {
                return (TrackInfoCopy.problem(problem), true)
            }
            if form.hasMixedField { return (TrackInfoCopy.mixedFooter, false) }
            return (TrackInfoCopy.albumArtistFooter, false)
        case .numbers:
            if let problem = form.problem, [.badTrackNumber, .badDiscNumber].contains(problem) {
                return (TrackInfoCopy.problem(problem), true)
            }
            return nil
        case .album:
            if form.problem == .badYear { return (TrackInfoCopy.problem(.badYear), true) }
            return (TrackInfoCopy.albumFooter, false)
        case .playback:
            if let problem = form.problem, TrackInfoCopy.isTimesProblem(problem) {
                return (TrackInfoCopy.problem(problem), true)
            }
            return (TrackInfoCopy.playbackFooter, false)
        case .file:
            return nil
        case .revert:
            return (TrackInfoCopy.editedFooter, false)
        }
    }

    private func footerContent(for index: Int) -> SectionFooterContent {
        let footer = footerText(for: index)
        return SectionFooterContent(text: footer?.text, color: footer?.isProblem == true ? .systemRed : .flaccySecondaryLabel)
    }

    private func loadFacts() {
        guard session.form.isSingleSong, let track = session.tracks.first, let snapshot = session.snapshots.first else { return }
        var rows: [(String, String)] = []
        if let badge = track.qualityBadge { rows.append((TrackInfoCopy.format, badge)) }
        if track.duration > 0 {
            rows.append((TrackInfoCopy.length, Duration.seconds(track.duration).formatted(.time(pattern: .minuteSecond))))
        }
        facts = rows
        reloadFileSection()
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
            var more = self.facts
            if let size = record.fileSize ?? record.remoteSize, size > 0 {
                more.append((TrackInfoCopy.size, ByteCountFormatter.size(size)))
            }
            more.append((TrackInfoCopy.plays, record.playCount.formatted()))
            more.append((TrackInfoCopy.lastPlayed, record.lastPlayed?.formatted(date: .abbreviated, time: .shortened) ?? TrackInfoCopy.never))
            more.append((TrackInfoCopy.added, record.dateAdded.formatted(date: .abbreviated, time: .omitted)))
            if let server = details.1 {
                more.append((TrackInfoCopy.location, TrackInfoCopy.onServer(server)))
            } else {
                more.append((TrackInfoCopy.location, path))
            }
            self.facts = more
            self.reloadFileSection()
        }
    }

    private func reloadFileSection() {
        guard let index = sections.firstIndex(where: { $0.section == .file }) else { return }
        sections[index].rows = facts.map { .fact($0.label) }
        guard isViewLoaded else { return }
        tableView.reloadSections(IndexSet(integer: index), with: .none)
    }

    override func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch sections[section].section {
        case .song: session.form.isSingleSong ? TrackInfoCopy.songSection : TrackInfoCopy.detailsSection
        case .numbers: TrackInfoCopy.numbersSection
        case .album: TrackInfoCopy.albumSection
        case .playback: TrackInfoCopy.playbackSection
        case .file: TrackInfoCopy.fileSection
        case .revert: nil
        }
    }

    override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard footerText(for: section) != nil else { return nil }
        let footer = tableView.dequeueReusableHeaderFooterView(withIdentifier: "Footer")
        footer?.contentConfiguration = footerContent(for: section)
        return footer
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = sections[indexPath.section].rows[indexPath.row]
        if let cell = fieldCells[row] { return cell }
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        switch row {
        case .fact(let label):
            var content = UIListContentConfiguration.valueCell()
            content.text = label
            content.secondaryText = facts.first { $0.label == label }?.value
            content.secondaryTextProperties.numberOfLines = 3
            content.prefersSideBySideTextAndSecondaryText = true
            cell.contentConfiguration = content
            cell.selectionStyle = .none
        case .revert:
            var content = UIListContentConfiguration.cell()
            content.text = TrackInfoCopy.revert
            content.textProperties.color = .systemRed
            content.image = UIImage(systemName: "arrow.uturn.backward")
            content.imageProperties.tintColor = .systemRed
            cell.contentConfiguration = content
            cell.accessibilityIdentifier = "trackInfo.revert"
            cell.accessibilityTraits = .button
        default:
            break
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        sections[indexPath.section].rows[indexPath.row] == .revert
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard sections[indexPath.section].rows[indexPath.row] == .revert, !isSaving else { return }
        confirmRevert(from: tableView.cellForRow(at: indexPath))
    }

    override func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard case .fact(let label) = sections[indexPath.section].rows[indexPath.row],
              let value = facts.first(where: { $0.label == label })?.value
        else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            UIMenu(children: [UIAction(title: String(localized: "Copy"), image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.string = value
            }])
        }
    }

    /// Asks before typed changes go. Once they are on their way into the files there is nothing left to ask.
    private func cancelTapped() {
        guard session.form.hasChanges, !isSaving else {
            dismiss(animated: true)
            return
        }
        confirmDiscard()
    }

    func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
        confirmDiscard()
    }

    private func confirmDiscard() {
        notification.notificationOccurred(.warning)
        let alert = UIAlertController(title: TrackInfoCopy.discardQuestion, message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: TrackInfoCopy.discard, style: .destructive) { [weak self] _ in
            self?.dismiss(animated: true)
        })
        alert.addAction(UIAlertAction(title: TrackInfoCopy.keepEditing, style: .cancel))
        alert.popoverPresentationController?.barButtonItem = navigationItem.leftBarButtonItem
        present(alert, animated: true)
    }

    private func confirmRevert(from cell: UITableViewCell?) {
        notification.notificationOccurred(.warning)
        let fromServer = session.tracks.allSatisfy { $0.remoteSong != nil }
        let alert = UIAlertController(
            title: fromServer ? TrackInfoCopy.revertServerQuestion : TrackInfoCopy.revertFileQuestion,
            message: TrackInfoCopy.revertMessage,
            preferredStyle: .actionSheet
        )
        alert.addAction(UIAlertAction(title: TrackInfoCopy.revertButton, style: .destructive) { [weak self] _ in
            self?.revert()
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.popoverPresentationController?.sourceView = cell ?? view
        alert.popoverPresentationController?.sourceRect = cell?.bounds ?? view.bounds
        present(alert, animated: true)
    }

    private func saveTapped() {
        view.endEditing(true)
        guard session.form.canSave, !isSaving else { return }
        isSaving = true
        formChanged()
        let session = self.session
        Task { @MainActor in
            do {
                let outcome = try await TrackInfoService.save(session)
                finish(with: outcome, message: TrackInfoCopy.saved, tagFailureMessage: TrackInfoCopy.saveTagFailures)
            } catch {
                fail(error)
            }
        }
    }

    private func revert() {
        isSaving = true
        formChanged()
        let session = self.session
        Task { @MainActor in
            do {
                let outcome = try await TrackInfoService.revert(session)
                finish(with: outcome, message: TrackInfoCopy.reverted, tagFailureMessage: TrackInfoCopy.revertTagFailures)
            } catch {
                fail(error)
            }
        }
    }

    private func finish(
        with outcome: TrackInfoService.Outcome, message: String,
        tagFailureMessage: ([TrackInfoService.TagWriteFailure]) -> String
    ) {
        let failures = outcome.tagFailures
        notification.notificationOccurred(failures.isEmpty ? .success : .warning)
        let toast = failures.isEmpty ? message : tagFailureMessage(failures)
        let tell = { [onSaved, weak host] in
            onSaved?(outcome.tracks)
            if let view = host?.view { ToastView.show(toast, in: view, style: failures.isEmpty ? .success : .error) }
        }
        guard isOpen else { return tell() }
        dismiss(animated: true, completion: tell)
    }

    /// Whether the sheet is still there: a person may close it while its changes are on their way into the files.
    private var isOpen: Bool {
        guard let sheet = navigationController else { return false }
        return sheet.presentingViewController != nil && !sheet.isBeingDismissed
    }

    private func fail(_ error: Error) {
        MidgarLog.error("Get Info save failed: \(error.localizedDescription)", category: .content)
        isSaving = false
        formChanged()
        notification.notificationOccurred(.error)
        let shown: UIView = isOpen ? view : host?.view ?? view
        ToastView.show(TrackInfoCopy.saveFailed(error.localizedDescription), in: shown, style: .error)
    }
}
