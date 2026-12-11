import FlaccyCore
import FlaccyEngine
import MidgarCommerce
import MidgarCore
import UIKit

/// Make a Playlist on iPhone and iPad: a sentence, then the playlist made from the person's own library, to play,
/// save as an ordinary playlist or change with another sentence.
final class PlaylistMakerViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UITextViewDelegate {

    private enum Phase {
        case asking
        case working(PlaylistMakerStep)
        case made(PlaylistDraft)
        case failed(PlaylistMakerFailure)
    }

    private static let padding: CGFloat = 20
    private static let fieldInset: CGFloat = 12
    private static let artworkSize = CGSize(width: 44, height: 44)
    private static let cell = "song"

    private let service: PlaylistMakerService
    private let feedback = UIImpactFeedbackGenerator(style: .light)
    private let table = UITableView(frame: .zero, style: .plain)
    private let header = UIStackView()
    private let inputBox = UIView()
    private let field = UITextView()
    private let placeholderLabel = UILabel()
    private lazy var makeButton = button(PlaylistMakerCopy.make, filled: true) { [weak self] in self?.makeTapped() }
    private let explanationLabel = UILabel()
    private let examples = UIStackView()
    private let examplesScroll = UIScrollView()
    private let coverStrip = UIStackView()
    private let coverStripHost = UIView()
    private var coverViews: [UIImageView] = []
    private let nameEditButton = UIButton(type: .system)
    private var customName: String?
    private let statusRow = UIStackView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let statusLabel = UILabel()
    private let failureLabel = UILabel()
    private lazy var failureButton = button("", filled: false) { [weak self] in self?.failureAction?() }
    private let nameLabel = UILabel()
    private let summaryLabel = UILabel()
    private let noteLabel = UILabel()
    private let actions = UIStackView()
    private lazy var playButton = button(PlaylistMakerCopy.play, filled: true) { [weak self] in self?.playTapped() }
    private lazy var saveButton = button(PlaylistMakerCopy.save, filled: false) { [weak self] in self?.saveTapped() }
    private lazy var changeButton = button(PlaylistMakerCopy.changeIt, filled: false) { [weak self] in self?.changeTapped() }
    private lazy var shareButton = iconButton("square.and.arrow.up", label: String(localized: "Share Playlist")) { [weak self] in
        self?.shareTapped()
    }
    private var failureAction: (() -> Void)?
    private var work: Task<Void, Never>?
    private var isSaved = false
    private var phase: Phase = .asking {
        didSet { render() }
    }

    init(service: PlaylistMakerService = .shared) {
        self.service = service
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError()
    }

    /// Presents Make a Playlist as a sheet. With `request` it starts making that playlist at once.
    @discardableResult
    static func present(from presenter: UIViewController, request: String? = nil) -> PlaylistMakerViewController {
        let maker = PlaylistMakerViewController()
        let navigation = UINavigationController(rootViewController: maker)
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        presenter.present(navigation, animated: true) {
            guard let request else { return }
            maker.ask(request)
        }
        return maker
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = PlaylistMakerCopy.title
        view.backgroundColor = .flaccyBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .close,
            primaryAction: UIAction { [weak self] _ in
                self?.feedback.impactOccurred()
                self?.dismiss(animated: true)
            }
        )
        buildHeader()
        buildTable()
        render()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        FlaccyLifestream.opened(.playlistMaker)
        if case .asking = phase, field.text.isEmpty { field.becomeFirstResponder() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || navigationController?.isBeingDismissed == true { work?.cancel() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        fitHeader()
    }

    private func buildTable() {
        table.translatesAutoresizingMaskIntoConstraints = false
        table.dataSource = self
        table.delegate = self
        table.register(UITableViewCell.self, forCellReuseIdentifier: Self.cell)
        table.keyboardDismissMode = .onDrag
        table.tableHeaderView = header
        view.addSubview(table)
        NSLayoutConstraint.activate([
            table.topAnchor.constraint(equalTo: view.topAnchor),
            table.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            table.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            table.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
    }

    private func buildHeader() {
        header.axis = .vertical
        header.spacing = 14
        header.alignment = .fill
        header.isLayoutMarginsRelativeArrangement = true
        header.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: Self.padding, bottom: 12, trailing: Self.padding)

        buildField()
        header.addArrangedSubview(inputBox)
        header.addArrangedSubview(row(makeButton))

        spinner.startAnimating()
        configure(statusLabel, style: .subheadline, color: .flaccySecondaryLabel)
        statusRow.axis = .horizontal
        statusRow.spacing = 10
        statusRow.alignment = .center
        statusRow.addArrangedSubview(spinner)
        statusRow.addArrangedSubview(statusLabel)
        header.addArrangedSubview(statusRow)

        configure(failureLabel, style: .callout, color: .flaccyLabel)
        header.addArrangedSubview(failureLabel)
        header.addArrangedSubview(row(failureButton))

        examples.axis = .horizontal
        examples.spacing = 8
        examples.alignment = .center
        for recipe in PlaylistMakerCopy.recipes {
            examples.addArrangedSubview(chip(recipe))
        }
        examplesScroll.showsHorizontalScrollIndicator = false
        examplesScroll.contentInset = UIEdgeInsets(top: 0, left: Self.padding, bottom: 0, right: Self.padding)
        examplesScroll.addSubview(examples)
        examples.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            examples.topAnchor.constraint(equalTo: examplesScroll.contentLayoutGuide.topAnchor),
            examples.bottomAnchor.constraint(equalTo: examplesScroll.contentLayoutGuide.bottomAnchor),
            examples.leadingAnchor.constraint(equalTo: examplesScroll.contentLayoutGuide.leadingAnchor),
            examples.trailingAnchor.constraint(equalTo: examplesScroll.contentLayoutGuide.trailingAnchor),
            examples.heightAnchor.constraint(equalTo: examplesScroll.frameLayoutGuide.heightAnchor),
        ])
        header.addArrangedSubview(examplesScroll)
        examplesScroll.heightAnchor.constraint(equalToConstant: 38).isActive = true
        configure(explanationLabel, style: .footnote, color: .flaccySecondaryLabel)
        explanationLabel.text = PlaylistMakerCopy.explanation
        header.addArrangedSubview(explanationLabel)

        coverStrip.axis = .horizontal
        coverStrip.spacing = 4
        coverStrip.alignment = .center
        coverStrip.isHidden = false
        coverStripHost.isHidden = true
        for _ in 0..<6 {
            let view = UIImageView()
            view.contentMode = .scaleAspectFill
            view.clipsToBounds = true
            view.layer.themedCornerRadius = 7
            view.layer.cornerCurve = .continuous
            view.backgroundColor = .flaccySecondaryBackground
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalToConstant: 46).isActive = true
            view.heightAnchor.constraint(equalToConstant: 46).isActive = true
            coverViews.append(view)
            coverStrip.addArrangedSubview(view)
        }
        coverStrip.translatesAutoresizingMaskIntoConstraints = false
        coverStripHost.addSubview(coverStrip)
        NSLayoutConstraint.activate([
            coverStrip.topAnchor.constraint(equalTo: coverStripHost.topAnchor),
            coverStrip.bottomAnchor.constraint(equalTo: coverStripHost.bottomAnchor),
            coverStrip.leadingAnchor.constraint(equalTo: coverStripHost.leadingAnchor),
            coverStrip.trailingAnchor.constraint(lessThanOrEqualTo: coverStripHost.trailingAnchor),
            coverStrip.widthAnchor.constraint(equalToConstant: 296),
        ])
        header.addArrangedSubview(coverStripHost)

        configure(nameLabel, style: .title2, color: .flaccyLabel, weight: .bold)
        nameLabel.accessibilityTraits = .header
        let nameRow = UIStackView(arrangedSubviews: [nameLabel, nameEditButton, UIView()])
        nameRow.axis = .horizontal
        nameRow.spacing = 8
        nameRow.alignment = .firstBaseline
        nameEditButton.setImage(UIImage(systemName: "pencil"), for: .normal)
        nameEditButton.accessibilityLabel = String(localized: "Name the playlist")
        nameEditButton.addAction(UIAction { [weak self] _ in self?.editNameTapped() }, for: .touchUpInside)
        header.addArrangedSubview(nameRow)
        header.setCustomSpacing(2, after: nameRow)
        configure(summaryLabel, style: .subheadline, color: .flaccySecondaryLabel)
        header.addArrangedSubview(summaryLabel)
        configure(noteLabel, style: .footnote, color: .flaccySecondaryLabel)
        header.addArrangedSubview(noteLabel)
        actions.axis = .horizontal
        actions.spacing = 10
        actions.alignment = .center
        [playButton, saveButton, changeButton, shareButton, UIView()].forEach(actions.addArrangedSubview)
        header.addArrangedSubview(actions)
    }

    /// The sentence field: it grows with what is typed, and its hint wraps instead of being cut off in the
    /// languages where it runs long. The hint sits beside the text view, not inside it, so it can hold the box
    /// open to its own height.
    private func buildField() {
        inputBox.backgroundColor = .flaccySecondaryBackground
        inputBox.layer.themedCornerRadius = 12
        inputBox.layer.cornerCurve = .continuous

        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.backgroundColor = .clear
        field.isScrollEnabled = false
        field.textContainerInset = UIEdgeInsets(top: Self.fieldInset, left: Self.fieldInset, bottom: Self.fieldInset, right: Self.fieldInset)
        field.textContainer.lineFragmentPadding = 0
        field.returnKeyType = .go
        field.enablesReturnKeyAutomatically = true
        field.delegate = self
        field.accessibilityLabel = PlaylistMakerCopy.title
        field.accessibilityHint = PlaylistMakerCopy.placeholder

        configure(placeholderLabel, style: .body, color: .placeholderText)
        placeholderLabel.text = PlaylistMakerCopy.placeholder
        placeholderLabel.isAccessibilityElement = false

        for view in [placeholderLabel, field] {
            view.translatesAutoresizingMaskIntoConstraints = false
            inputBox.addSubview(view)
        }
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: inputBox.topAnchor),
            field.leadingAnchor.constraint(equalTo: inputBox.leadingAnchor),
            field.trailingAnchor.constraint(equalTo: inputBox.trailingAnchor),
            field.bottomAnchor.constraint(equalTo: inputBox.bottomAnchor),
            placeholderLabel.topAnchor.constraint(equalTo: inputBox.topAnchor, constant: Self.fieldInset),
            placeholderLabel.leadingAnchor.constraint(equalTo: inputBox.leadingAnchor, constant: Self.fieldInset),
            placeholderLabel.trailingAnchor.constraint(equalTo: inputBox.trailingAnchor, constant: -Self.fieldInset),
            placeholderLabel.bottomAnchor.constraint(lessThanOrEqualTo: inputBox.bottomAnchor, constant: -Self.fieldInset),
        ])
    }

    /// Puts `request` in the field and makes its playlist.
    private func ask(_ request: String) {
        field.text = request
        requestChanged()
        makeTapped()
    }

    /// Shows the hint only while nothing is typed, and lets the header follow the field's new height.
    private func requestChanged() {
        placeholderLabel.isHidden = !field.text.isEmpty
        updateMakeButton()
        view.setNeedsLayout()
    }

    /// A table header is not laid out by Auto Layout, so its height is measured for the table's width each time
    /// the content or the width changes.
    private func fitHeader() {
        let width = table.bounds.width
        guard width > 0 else { return }
        let height = header.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        ).height
        guard abs(header.frame.height - height) > 0.5 || abs(header.frame.width - width) > 0.5 else { return }
        header.frame = CGRect(x: 0, y: 0, width: width, height: height)
        table.tableHeaderView = header
    }

    private func render() {
        guard isViewLoaded else { return }
        var isAsking = false
        var step: PlaylistMakerStep?
        var draft: PlaylistDraft?
        var failure: PlaylistMakerFailure?
        switch phase {
        case .asking: isAsking = true
        case .working(let current): step = current
        case .made(let made): draft = made
        case .failed(let reason): failure = reason
        }
        examplesScroll.isHidden = !(isAsking || failure?.invitesAnotherRequest == true)
        explanationLabel.isHidden = draft != nil
        statusRow.isHidden = step == nil
        statusLabel.text = step.map(PlaylistMakerCopy.step)
        field.isEditable = step == nil
        failureLabel.isHidden = failure == nil
        failureLabel.text = failure.map(PlaylistMakerCopy.failure)
        showAction(for: failure)
        [coverStripHost, summaryLabel, actions].forEach { $0.isHidden = draft == nil }
        nameEditButton.isHidden = draft == nil
        shareButton.isHidden = draft == nil
        nameLabel.text = customName ?? draft?.title
        if let draft { showCovers(of: draft.tracks) }
        summaryLabel.text = draft.map { PlaylistMakerCopy.summary(songs: $0.tracks.count, seconds: $0.seconds) }
        noteLabel.text = draft?.note
        noteLabel.isHidden = draft?.note.isEmpty ?? true
        saveButton.configuration?.title = isSaved ? PlaylistMakerCopy.saved : PlaylistMakerCopy.save
        saveButton.isEnabled = !isSaved
        style(makeButton, filled: draft == nil)
        updateMakeButton()
        table.reloadData()
        view.setNeedsLayout()
        if let draft {
            UIAccessibility.post(notification: .screenChanged, argument: nameLabel)
            MidgarLog.info("Showing a made playlist of \(draft.tracks.count) songs", category: .ui)
        } else if failure != nil {
            UIAccessibility.post(notification: .layoutChanged, argument: failureLabel)
        }
    }

    private func showAction(for failure: PlaylistMakerFailure?) {
        switch failure {
        case .needsEntitlement:
            failureButton.configuration?.title = PlaylistMakerCopy.seePlans
            failureAction = { [weak self] in
                guard let self else { return }
                PaywallViewController.presentSheet(from: self)
            }
        case .unreachable, .unavailable:
            failureButton.configuration?.title = PlaylistMakerCopy.tryAgain
            failureAction = { [weak self] in self?.makeTapped() }
        case .emptyLibrary, .quotaReached, .nothingFits, .declined, .unavailableInRegion, nil:
            failureAction = nil
        }
        failureButton.superview?.isHidden = failureAction == nil
    }

    private func updateMakeButton() {
        var isWorking = false
        if case .working = phase { isWorking = true }
        makeButton.isEnabled = !isWorking && !request.isEmpty
    }

    private var request: String {
        String((field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(PlaylistMakerService.longestRequest))
    }

    private func makeTapped() {
        let request = request
        guard !request.isEmpty else { return }
        feedback.impactOccurred()
        field.resignFirstResponder()
        isSaved = false
        customName = nil
        run { service, progress in await service.make(request, progress: progress) }
    }

    private func changeTapped() {
        guard case .made(let draft) = phase else { return }
        feedback.impactOccurred()
        let alert = UIAlertController(title: PlaylistMakerCopy.changeIt, message: nil, preferredStyle: .alert)
        alert.addTextField { $0.placeholder = PlaylistMakerCopy.changePlaceholder }
        alert.addAction(UIAlertAction(title: PlaylistMakerCopy.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: PlaylistMakerCopy.change, style: .default) { [weak self, weak alert] _ in
            let instruction = (alert?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let self, !instruction.isEmpty else { return }
            isSaved = false
            customName = nil
            run { service, progress in await service.change(draft, to: instruction, progress: progress) }
        })
        present(alert, animated: true)
    }

    /// Runs one making or changing of a playlist, showing each step, and shows what came back.
    private func run(
        _ job: @escaping @Sendable (PlaylistMakerService, @escaping @Sendable (PlaylistMakerStep) -> Void) async -> Result<PlaylistDraft, PlaylistMakerFailure>
    ) {
        work?.cancel()
        phase = .working(.readingLibrary)
        let service = service
        let progress: @Sendable (PlaylistMakerStep) -> Void = { [weak self] step in
            Task { @MainActor [weak self] in
                guard let self, case .working = self.phase else { return }
                self.phase = .working(step)
            }
        }
        work = Task { [weak self] in
            let result = await job(service, progress)
            guard !Task.isCancelled, let self else { return }
            switch result {
            case .success(let draft):
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                phase = .made(draft)
            case .failure(let failure):
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                phase = .failed(failure)
            }
        }
    }

    private func playTapped() {
        guard case .made(let draft) = phase else { return }
        feedback.impactOccurred()
        AudioPlayer.shared.play(draft.tracks, startingAt: 0)
        dismiss(animated: true)
    }

    private func saveTapped() {
        guard case .made(let draft) = phase, !isSaved else { return }
        do {
            let playlist = try service.save(draft, named: customName, path: TrackContextMenu.relativePath(for:))
            isSaved = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            NotificationCenter.default.post(name: Self.didSave, object: nil)
            ToastView.show(PlaylistMakerCopy.savedAs(playlist.name), in: view, style: .success)
            render()
            ReviewPrompt.note(.good(.creation), from: self)
        } catch {
            MidgarLog.failure(.storage, .unknown, "Saving a made playlist failed: \(error.localizedDescription)", category: .database)
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            ToastView.show(PlaylistMakerCopy.saveFailed, in: view, style: .error)
        }
    }

    /// Posted when a made playlist was saved, so lists of playlists read the database again.
    static let didSave = Notification.Name("PlaylistMakerDidSave")

    func textViewDidChange(_ textView: UITextView) {
        requestChanged()
    }

    /// Return makes the playlist: a request is one sentence, never several lines.
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard text == "\n" else { return true }
        makeTapped()
        return false
    }

    private var tracks: [Track] {
        if case .made(let draft) = phase { return draft.tracks }
        return []
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        tracks.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: Self.cell, for: indexPath)
        let track = tracks[indexPath.row]
        var content = UIListContentConfiguration.subtitleCell()
        content.text = track.title
        content.secondaryText = "\(track.artist) · \(Self.clock(track.duration))"
        content.secondaryTextProperties.color = .flaccySecondaryLabel
        content.imageProperties.maximumSize = Self.artworkSize
        content.imageProperties.reservedLayoutSize = Self.artworkSize
        content.imageProperties.cornerRadius = 6
        content.directionalLayoutMargins.leading = Self.padding
        content.directionalLayoutMargins.trailing = Self.padding
        if let cached = AlbumArtworkCache.shared.thumbnail(forAlbum: track.albumTitle, artist: track.artist) {
            content.image = cached
        } else {
            content.image = UIImage(systemName: "music.note")
            content.imageProperties.tintColor = .flaccyTertiaryLabel
            loadArtwork(of: track, into: tableView)
        }
        cell.contentConfiguration = content
        cell.selectionStyle = .default
        return cell
    }

    /// Fetches a row's album cover and, when it arrives, shows it on whichever row holds that song by then.
    private func loadArtwork(of track: Track, into tableView: UITableView) {
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: track.albumTitle, artist: track.artist) { [weak self, weak tableView] image in
            guard let self, let tableView, let image,
                  let row = tracks.firstIndex(where: { $0.fileURL == track.fileURL }),
                  let cell = tableView.cellForRow(at: IndexPath(row: row, section: 0)),
                  var content = cell.contentConfiguration as? UIListContentConfiguration else { return }
            content.image = image
            content.imageProperties.tintColor = nil
            cell.contentConfiguration = content
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        feedback.impactOccurred()
        AudioPlayer.shared.play(tracks, startingAt: indexPath.row)
        dismiss(animated: true)
    }

    private static func clock(_ duration: TimeInterval) -> String {
        let seconds = Int(duration.rounded())
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }

    private func row(_ button: UIButton) -> UIStackView {
        let row = UIStackView(arrangedSubviews: [button, UIView()])
        row.axis = .horizontal
        return row
    }

    /// A recipe under the sentence field: a picture, a few words, and the
    /// sentence it asks for.
    private func chip(_ recipe: (title: String, sentence: String, symbol: String)) -> UIButton {
        var configuration = UIButton.Configuration.tinted()
        configuration.title = recipe.title
        configuration.image = UIImage(systemName: recipe.symbol)
        configuration.imagePadding = 6
        configuration.cornerStyle = .capsule
        configuration.baseForegroundColor = .flaccyLabel
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14)
        let chip = UIButton(configuration: configuration)
        chip.maximumContentSizeCategory = .accessibilityMedium
        chip.accessibilityLabel = recipe.sentence
        chip.addAction(UIAction { [weak self] _ in self?.ask(recipe.sentence) }, for: .touchUpInside)
        return chip
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: symbol)
        configuration.baseForegroundColor = .flaccyLabel
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
        button.accessibilityLabel = label
        return button
    }

    /// Shows the made playlist's first album covers as a small stack above
    /// its name, so the result looks like a record before it is saved.
    private func showCovers(of tracks: [Track]) {
        let albums = PlaylistCover.mosaicAlbums(tracks.map { (title: $0.albumTitle, artist: $0.artist) })
        for (index, view) in coverViews.enumerated() {
            guard index < albums.count else {
                view.isHidden = true
                view.image = nil
                continue
            }
            let album = albums[index]
            view.isHidden = false
            view.image = AlbumArtworkCache.shared.thumbnail(forAlbum: album.title, artist: album.artist)
                ?? UIImage(systemName: "music.note")
            if view.image?.isSymbolImage == true {
                view.tintColor = .flaccyTertiaryLabel
            }
        }
    }

    /// Lets the person give the made playlist the name they want before saving.
    private func editNameTapped() {
        guard case .made(let draft) = phase else { return }
        feedback.impactOccurred()
        let alert = UIAlertController(title: String(localized: "Name the playlist"), message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = self.customName ?? draft.title
            field.placeholder = draft.title
            field.autocapitalizationType = .words
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: PlaylistMakerCopy.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Name"), style: .default) { [weak self, weak alert] _ in
            guard let self else { return }
            let typed = (alert?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            self.customName = typed.isEmpty || typed == draft.title ? nil : typed
            self.render()
        })
        present(alert, animated: true)
    }

    private func shareTapped() {
        guard case .made(let draft) = phase else { return }
        feedback.impactOccurred()
        PlaylistSharing.present(name: customName ?? draft.title, tracks: draft.tracks, from: self)
    }

    private func button(_ title: String, filled: Bool, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(configuration: .plain(), primaryAction: UIAction { _ in action() })
        button.configuration?.title = title
        style(button, filled: filled)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        return button
    }

    /// Gives a button the filled look of the one thing to do next, or the quiet look of the rest, keeping its words.
    private func style(_ button: UIButton, filled: Bool) {
        var config = filled ? UIButton.Configuration.filled() : UIButton.Configuration.bordered()
        config.cornerStyle = .capsule
        config.title = button.configuration?.title
        button.configuration = config
    }

    private func configure(_ label: UILabel, style: UIFont.TextStyle, color: UIColor, weight: UIFont.Weight? = nil) {
        if let weight {
            let base = UIFont.preferredFont(forTextStyle: style)
            label.font = UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: base.pointSize, weight: weight))
        } else {
            label.font = .preferredFont(forTextStyle: style)
        }
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = 0
    }
}
