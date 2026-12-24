import MidgarUI
import PhotosUI
import MidgarCore
import UIKit
import UniformTypeIdentifiers

/// The sheet where a person chooses a cover for an album or a playlist: frame
/// the current one, bring their own from Photos, Files, the clipboard or a
/// drop, pick one of the playlist's own albums, or pick a match found online.
/// Nothing is written until Save.
final class ArtworkEditorViewController: UIViewController {

    private enum Origin: Equatable {
        case playlist(String)
        case online(ArtworkCandidate.ID)
        case elsewhere
    }

    var onSaved: (() -> Void)?

    private let subject: ArtworkSubject
    private let hasCustomCover: Bool
    private let cropView = ArtworkCropView()
    private let backdropImageView = UIImageView()
    private let infoLabel = UILabel()
    private let scrollView = UIScrollView()
    private let content = UIStackView()
    private let sourceRow = UIStackView()
    private let columns = UIStackView()
    private var cropSide: NSLayoutConstraint!
    private lazy var online = OnlineCoverSection(subject: subject)
    private let shelfHeader = UILabel()
    private var shelfView: UICollectionView!
    private var shelfDataSource: UICollectionViewDiffableDataSource<Int, String>!
    private var shelfItems = [String: LocalArtworkItem]()
    /// Where the picture in the frame came from. A pick is marked at once, and this mark returns when its picture does not come.
    private var framed = Origin.elsewhere
    private var marked = Origin.elsewhere
    private var shelfTask: Task<Void, Never>?
    private let resetButton = UIButton(type: .system)
    private var saveButton: UIBarButtonItem!
    private var loadTask: Task<Void, Never>?
    private var hasReplacedImage = false
    private var didApplyCurrentArtwork = false

    init(subject: ArtworkSubject) {
        self.subject = subject
        self.hasCustomCover = AlbumArtworkEditor.hasCustomCover(subject)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        loadTask?.cancel()
        shelfTask?.cancel()
    }

    static var menuTitle: String { String(localized: "Edit Artwork…") }

    /// Opens the sheet for the album `track` is on, or says the song has left the library, the one way a song has no album.
    static func editAlbum(of track: Track, from presenter: UIViewController) {
        guard let album = TrackContextMenu.album(of: track, in: presenter) else { return }
        edit(ArtworkSubject(album: album), from: presenter)
    }

    /// Opens the sheet over `presenter`, which then says that the cover was changed.
    static func edit(_ subject: ArtworkSubject, from presenter: UIViewController) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        present(for: subject, from: presenter) { [weak presenter] in
            guard let presenter else { return }
            ToastView.show(String(localized: "Artwork updated"), in: presenter.view, style: .success)
        }
    }

    @discardableResult
    static func present(
        for subject: ArtworkSubject, from presenter: UIViewController, onSaved: (() -> Void)? = nil
    ) -> ArtworkEditorViewController {
        let editor = ArtworkEditorViewController(subject: subject)
        editor.onSaved = onSaved
        let navigation = UINavigationController(rootViewController: editor)
        navigation.overrideUserInterfaceStyle = .dark
        navigation.modalPresentationStyle = .pageSheet
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        presenter.present(navigation, animated: true)
        return editor
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        title = subject.isPlaylist ? String(localized: "Playlist Cover") : String(localized: "Artwork")
        if #available(iOS 26, *) { navigationItem.subtitle = subject.subtitle }
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.cancel() }
        )
        saveButton = UIBarButtonItem(
            title: String(localized: "Save"), style: .done, target: self, action: #selector(save)
        )
        saveButton.isEnabled = false
        navigationItem.rightBarButtonItem = saveButton
        isModalInPresentation = false
        navigationController?.presentationController?.delegate = self

        setupBackdrop()
        setupContent()
        setupDrop()
        loadCurrentArtwork()
        loadPlaylistShelf()
        online.onPick = { [weak self] candidate, picture in self?.pick(candidate, picture) }
        online.start()

        NotificationCenter.default.addObserver(
            self, selector: #selector(pasteboardChanged), name: UIPasteboard.changedNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardFrameChanged(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil
        )
    }

    private var hasUnsavedChanges: Bool { hasReplacedImage || cropView.hasUserFraming }

    private func cancel() {
        guard let presentation = navigationController?.presentationController else {
            dismiss(animated: true)
            return
        }
        if hasUnsavedChanges {
            presentationControllerDidAttemptToDismiss(presentation)
        } else {
            dismiss(animated: true)
        }
    }

    private func setupBackdrop() {
        backdropImageView.contentMode = .scaleAspectFill
        backdropImageView.clipsToBounds = true
        backdropImageView.alpha = 0
        backdropImageView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(backdropImageView)

        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
        blur.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(blur)

        let scrim = UIView()
        scrim.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        scrim.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrim)

        for overlay in [backdropImageView, blur, scrim] {
            NSLayoutConstraint.activate([
                overlay.topAnchor.constraint(equalTo: view.topAnchor),
                overlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                overlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                overlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
        }
    }

    private func setupContent() {
        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .onDrag
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        columns.spacing = 18
        columns.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(columns)
        let framing = UIStackView()
        framing.axis = .vertical
        framing.spacing = 14
        content.axis = .vertical
        content.spacing = 18
        columns.addArrangedSubview(framing)
        columns.addArrangedSubview(content)

        let cropHolder = UIView()
        cropHolder.translatesAutoresizingMaskIntoConstraints = false
        cropHolder.layer.shadowColor = UIColor.black.cgColor
        cropHolder.layer.shadowOpacity = 0.5
        cropHolder.layer.shadowOffset = CGSize(width: 0, height: 14)
        cropHolder.layer.shadowRadius = 28
        cropView.translatesAutoresizingMaskIntoConstraints = false
        cropView.onFramingChanged = { [weak self] in self?.refreshSaveState() }
        cropHolder.addSubview(cropView)
        cropSide = cropView.widthAnchor.constraint(equalToConstant: Self.largestCrop)
        cropSide.priority = .defaultHigh
        let snugHolder = cropHolder.widthAnchor.constraint(equalTo: cropView.widthAnchor)
        snugHolder.priority = .defaultLow
        NSLayoutConstraint.activate([
            cropView.topAnchor.constraint(equalTo: cropHolder.topAnchor),
            cropView.bottomAnchor.constraint(equalTo: cropHolder.bottomAnchor),
            cropView.centerXAnchor.constraint(equalTo: cropHolder.centerXAnchor),
            cropView.heightAnchor.constraint(equalTo: cropView.widthAnchor),
            cropSide,
            cropView.widthAnchor.constraint(lessThanOrEqualTo: cropHolder.widthAnchor),
            snugHolder,
        ])
        framing.addArrangedSubview(cropHolder)

        infoLabel.font = .scaled(.footnote, size: 13, weight: .medium)
        infoLabel.textColor = UIColor.white.withAlphaComponent(0.6)
        infoLabel.textAlignment = .center
        infoLabel.numberOfLines = 2
        infoLabel.setContentCompressionResistancePriority(.fittingSizeLevel, for: .horizontal)
        infoLabel.text = subject.isPlaylist && !hasCustomCover
            ? String(localized: "Choose a picture for this playlist")
            : String(localized: "Pinch and drag to frame the cover")
        framing.addArrangedSubview(infoLabel)

        sourceRow.axis = .horizontal
        sourceRow.distribution = .fillEqually
        sourceRow.spacing = 10
        sourceRow.addArrangedSubview(makeSourceButton(
            title: String(localized: "Photos"), image: "photo.on.rectangle"
        ) { [weak self] in self?.presentPhotoPicker() })
        sourceRow.addArrangedSubview(makeSourceButton(
            title: String(localized: "Files"), image: "folder"
        ) { [weak self] in self?.presentFilePicker() })
        sourceRow.addArrangedSubview(makeSourceButton(
            title: String(localized: "Paste"), image: "doc.on.clipboard"
        ) { [weak self] in self?.pasteFromClipboard() })
        content.addArrangedSubview(sourceRow)
        updatePasteAvailability()

        if subject.isPlaylist {
            setupPlaylistShelf()
        }

        content.addArrangedSubview(online)

        var resetConfig = UIButton.Configuration.plain()
        resetConfig.title = subject.isPlaylist
            ? String(localized: "Use Automatic Cover")
            : String(localized: "Use Original Artwork")
        resetConfig.image = UIImage(systemName: "arrow.uturn.backward")
        resetConfig.imagePadding = 6
        resetConfig.baseForegroundColor = .systemRed
        resetButton.configuration = resetConfig
        resetButton.addAction(UIAction { [weak self] _ in self?.confirmReset() }, for: .touchUpInside)
        resetButton.isHidden = !hasCustomCover
        content.addArrangedSubview(resetButton)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            columns.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 16),
            columns.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
            columns.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            columns.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
        ])
    }

    private static let largestCrop: CGFloat = 340
    private static let smallestCrop: CGFloat = 200

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        fitCrop()
    }

    /// Leaves room under the frame for the places a cover can come from, or puts them beside it on a phone held sideways.
    private func fitCrop() {
        let room = view.safeAreaLayoutGuide.layoutFrame.height
        guard room > 0 else { return }
        let isSideways = traitCollection.verticalSizeClass == .compact
        columns.axis = isSideways ? .horizontal : .vertical
        columns.alignment = isSideways ? .top : .fill
        let side = isSideways ? room - 60 : room * 0.4
        cropSide.constant = min(max(side.rounded(), Self.smallestCrop), Self.largestCrop)
    }

    private func setupPlaylistShelf() {
        shelfHeader.text = String(localized: "From This Playlist")
        shelfHeader.font = .scaled(.headline, size: 17, weight: .semibold)
        shelfHeader.textColor = .white
        shelfHeader.isHidden = true
        content.addArrangedSubview(shelfHeader)

        shelfView = ArtworkTileCell.makeShelf(delegate: self)
        shelfView.isHidden = true
        shelfView.heightAnchor.constraint(equalToConstant: ArtworkTileCell.size.height).isActive = true
        let registration = UICollectionView.CellRegistration<ArtworkTileCell, String> { [weak self] cell, _, id in
            guard let self, let item = self.shelfItems[id] else { return }
            cell.configure(
                image: item.thumbnail.map { UIImage(cgImage: $0) },
                title: item.label,
                detail: "\(item.pixelWidth) × \(item.pixelHeight)",
                accessibilityLabel: String(localized: "\(item.label), cover from this playlist"),
                isSelected: self.marked == .playlist(id)
            )
        }
        shelfDataSource = UICollectionViewDiffableDataSource(collectionView: shelfView) { view, indexPath, id in
            view.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: id)
        }
        content.addArrangedSubview(shelfView)
    }

    @objc private func keyboardFrameChanged(_ notification: Notification) {
        guard let end = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let duration = (notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        let overlap = max(0, view.bounds.maxY - view.convert(end, from: nil).minY)
        UIView.animate(withDuration: duration) {
            self.scrollView.contentInset.bottom = overlap
            self.scrollView.verticalScrollIndicatorInsets.bottom = overlap
            if overlap > 0, self.online.searchField.isFirstResponder { self.scrollSearchFieldIntoView() }
        }
    }

    func focusSearchField() {
        online.searchField.becomeFirstResponder()
    }

    private func scrollSearchFieldIntoView() {
        let field = scrollView.convert(online.searchField.bounds, from: online.searchField)
        let visibleBottom = scrollView.bounds.maxY - scrollView.adjustedContentInset.bottom
        let hidden = field.maxY + 16 - visibleBottom
        guard hidden > 0 else { return }
        let lowest = scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - scrollView.bounds.height
        scrollView.contentOffset.y = min(scrollView.contentOffset.y + hidden, max(lowest, 0))
    }

    private func loadPlaylistShelf() {
        guard subject.isPlaylist else { return }
        let subject = subject
        shelfTask = Task { [weak self] in
            let items = await Task.detached(priority: .userInitiated) {
                LocalArtworkFinder.playlistAlbumCovers(for: subject)
            }.value
            await MainActor.run {
                guard let self, !Task.isCancelled, !items.isEmpty else { return }
                self.shelfItems = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
                var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
                snapshot.appendSections([0])
                snapshot.appendItems(items.map(\.id))
                self.shelfDataSource.apply(snapshot, animatingDifferences: false)
                self.shelfHeader.isHidden = false
                self.shelfView.isHidden = false
            }
        }
    }

    /// Marks the picture that was picked on whichever shelf it lies, and takes the mark off the other.
    private func mark(_ origin: Origin) {
        marked = origin
        if case .online(let id) = origin { online.choose(id) } else { online.choose(nil) }
        guard shelfDataSource != nil else { return }
        var snapshot = shelfDataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        shelfDataSource.apply(snapshot, animatingDifferences: false)
    }

    /// Shows that a picture is on its way, with a small copy of it where there is one. A picture still on its way from an
    /// earlier pick is let go.
    private func expect(_ origin: Origin, preview: UIImage? = nil, message: String? = nil) {
        loadTask?.cancel()
        mark(origin)
        cropView.setLoading(true, preview: preview)
        if let message { infoLabel.text = message }
    }

    /// The picture that was in the frame stays there, and says why the new one did not come.
    private func giveUp(_ message: String) {
        cropView.setLoading(false)
        mark(framed)
        infoLabel.text = message
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    private func pick(_ candidate: ArtworkCandidate, _ picture: UIImage) {
        UISelectionFeedbackGenerator().selectionChanged()
        expect(.online(candidate.id), preview: picture, message: String(localized: "Loading \(candidate.source) cover…"))
        showCrop()
        loadTask = Task { [weak self] in
            let image = try? await OnlineArtworkSearch.download(candidate)
            guard let self, !Task.isCancelled else { return }
            guard let image else {
                return giveUp(String(localized: "Couldn't download that cover. Check your connection and try another."))
            }
            adopt(image, source: candidate.source, from: .online(candidate.id))
        }
    }

    private func selectShelfItem(_ id: String) {
        guard let item = shelfItems[id] else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        expect(
            .playlist(id), preview: item.thumbnail.map { UIImage(cgImage: $0) },
            message: String(localized: "Loading \(item.label) cover…")
        )
        showCrop()
        loadTask = Task { [weak self] in
            let image = await Task.detached(priority: .userInitiated) {
                (try? item.loadData()).flatMap { AlbumArtworkCache.decode($0, maxPixelSize: AlbumArtworkEditor.maximumSourcePixels) }
            }.value
            guard let self, !Task.isCancelled else { return }
            guard let image else { return giveUp(Self.unreadable) }
            adopt(image, source: item.label, from: .playlist(id))
        }
    }

    private static var unreadable: String { String(localized: "That file couldn't be read as an image.") }

    private func makeSourceButton(title: String, image: String, action: @escaping () -> Void) -> UIView {
        var config = UIButton.Configuration.plain()
        config.title = title
        config.image = UIImage(
            systemName: image, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        )
        config.imagePlacement = .top
        config.imagePadding = 6
        config.baseForegroundColor = .white
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 8, bottom: 12, trailing: 8)
        let button = WholeWordButton(configuration: config)
        button.titleFont = { .scaled(.footnote, size: 13, weight: .semibold) }
        button.addAction(UIAction { _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        }, for: .touchUpInside)
        let glass = LiquidGlass.view(cornerRadius: 16, interactive: true)
        button.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            button.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor),
            button.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
        ])
        return glass
    }

    private func setupDrop() {
        cropView.addInteraction(UIDropInteraction(delegate: self))
    }

    private func loadCurrentArtwork() {
        let apply: (UIImage?) -> Void = { [weak self] image in
            guard let self, !self.hasReplacedImage, !self.didApplyCurrentArtwork, let image else { return }
            self.didApplyCurrentArtwork = true
            self.cropView.setImage(image, userInitiated: false)
            self.setBackdrop(image)
            self.infoLabel.text = self.describe(image, source: String(localized: "Current artwork"))
        }
        let title = subject.cacheTitle
        let artist = subject.cacheArtist
        if let cached = AlbumArtworkCache.shared.artwork(forAlbum: title, artist: artist) {
            apply(cached)
        } else {
            AlbumArtworkCache.shared.loadArtwork(forAlbum: title, artist: artist, completion: apply)
        }
    }

    private func describe(_ image: UIImage, source: String) -> String {
        let width = Int(image.size.width * image.scale)
        let height = Int(image.size.height * image.scale)
        return [source, "\(width) × \(height)"].joinedByDots()
    }

    private func setBackdrop(_ image: UIImage) {
        UIView.transition(with: backdropImageView, duration: 0.35, options: .transitionCrossDissolve) {
            self.backdropImageView.image = image
            self.backdropImageView.alpha = 1
        }
    }

    private func adopt(_ image: UIImage, source: String, from origin: Origin = .elsewhere) {
        loadTask?.cancel()
        cropView.setLoading(false)
        framed = origin
        mark(origin)
        hasReplacedImage = true
        cropView.setImage(image, userInitiated: true)
        setBackdrop(image)
        infoLabel.text = describe(image, source: source)
        refreshSaveState()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        showCrop()
    }

    /// Brings the frame back into sight when the page was scrolled past it.
    private func showCrop() {
        let frame = scrollView.convert(cropView.bounds, from: cropView)
        guard frame.minY < scrollView.bounds.minY + scrollView.adjustedContentInset.top else { return }
        scrollView.setContentOffset(CGPoint(x: 0, y: -scrollView.adjustedContentInset.top), animated: true)
    }

    private func refreshSaveState() {
        saveButton.isEnabled = hasUnsavedChanges && cropView.hasImage
    }

    @objc private func pasteboardChanged() {
        updatePasteAvailability()
    }

    private func updatePasteAvailability() {
        let available = UIPasteboard.general.hasImages
        sourceRow.arrangedSubviews.last?.alpha = available ? 1 : 0.45
        sourceRow.arrangedSubviews.last?.isUserInteractionEnabled = available
    }

    private func presentPhotoPicker() {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        present(picker, animated: true)
    }

    private func presentFilePicker() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image], asCopy: true)
        picker.delegate = self
        present(picker, animated: true)
    }

    private func pasteFromClipboard() {
        guard let image = UIPasteboard.general.image else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        adopt(Self.downsampled(image), source: String(localized: "Clipboard"))
    }

    private func load(data: Data, source: String) {
        guard let image = AlbumArtworkCache.decode(data, maxPixelSize: AlbumArtworkEditor.maximumSourcePixels) else {
            return giveUp(Self.unreadable)
        }
        adopt(image, source: source)
    }

    private static func downsampled(_ image: UIImage) -> UIImage {
        guard let data = image.pngData(), let reduced = AlbumArtworkCache.decode(data, maxPixelSize: AlbumArtworkEditor.maximumSourcePixels) else {
            return image
        }
        return reduced
    }

    @objc private func save() {
        guard let image = cropView.croppedImage(side: AlbumArtworkEditor.outputPixelSize),
              let data = AlbumArtworkEditor.encode(image)
        else {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }
        saveButton.isEnabled = false
        let subject = subject
        Task { [weak self] in
            do {
                try await Task.detached { try AlbumArtworkEditor.save(data, for: subject) }.value
                await MainActor.run {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    self?.finish()
                }
            } catch {
                MidgarLog.error("Saving cover failed: \(error.localizedDescription)", category: .database)
                await MainActor.run {
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    self?.saveButton.isEnabled = true
                    self?.infoLabel.text = String(localized: "Couldn't save the artwork — the library database couldn't be written. Check free disk space and try again.")
                }
            }
        }
    }

    private func finish() {
        let callback = onSaved
        dismiss(animated: true) { callback?() }
    }

    private func confirmReset() {
        Self.confirmReset(for: subject, from: self, anchor: resetButton) { [weak self] in
            self?.performReset()
        }
    }

    private func performReset() {
        Self.reset(subject) { [weak self] succeeded in
            guard succeeded else { return }
            self?.finish()
        }
    }

    /// Asks before a chosen cover is removed, in the words of whatever it
    /// returns to: the files' own artwork for a release, the album mosaic for
    /// a playlist.
    static func confirmReset(
        for subject: ArtworkSubject, from presenter: UIViewController, anchor: UIView?, onConfirmed: @escaping () -> Void
    ) {
        let sheet = UIAlertController(
            title: subject.isPlaylist
                ? String(localized: "Use the automatic cover?")
                : String(localized: "Use the original artwork?"),
            message: subject.isPlaylist
                ? String(localized: "Your chosen picture will be removed and the playlist shows a mosaic of its albums again.")
                : String(localized: "Your chosen cover will be removed and the artwork from the music files is used again."),
            preferredStyle: .actionSheet
        )
        sheet.addAction(UIAlertAction(
            title: subject.isPlaylist ? String(localized: "Use Automatic") : String(localized: "Use Original"),
            style: .destructive
        ) { _ in onConfirmed() })
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        let source = anchor ?? presenter.view
        sheet.popoverPresentationController?.sourceView = source
        if anchor != nil {
            sheet.popoverPresentationController?.sourceRect = source?.bounds ?? .zero
        } else {
            let bounds = source?.bounds ?? .zero
            sheet.popoverPresentationController?.sourceRect = CGRect(x: bounds.midX, y: bounds.midY, width: 0, height: 0)
            sheet.popoverPresentationController?.permittedArrowDirections = []
        }
        presenter.present(sheet, animated: true)
    }

    /// Removes the chosen cover off the main thread and reports the outcome
    /// on it, with the haptic that matches.
    static func reset(_ subject: ArtworkSubject, completion: @escaping (Bool) -> Void) {
        Task {
            do {
                try await Task.detached { try AlbumArtworkEditor.reset(subject) }.value
                await MainActor.run {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    completion(true)
                }
            } catch {
                MidgarLog.error("Resetting cover failed: \(error.localizedDescription)", category: .database)
                await MainActor.run {
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    completion(false)
                }
            }
        }
    }
}

extension ArtworkEditorViewController: UICollectionViewDelegate {

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let id = shelfDataSource.itemIdentifier(for: indexPath) else { return }
        selectShelfItem(id)
    }
}

extension ArtworkEditorViewController: UIAdaptivePresentationControllerDelegate {

    func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
        !hasUnsavedChanges
    }

    func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: String(localized: "Discard Changes"), style: .destructive) { [weak self] _ in
            self?.dismiss(animated: true)
        })
        sheet.addAction(UIAlertAction(title: String(localized: "Keep Editing"), style: .cancel))
        sheet.popoverPresentationController?.barButtonItem = navigationItem.leftBarButtonItem
        present(sheet, animated: true)
    }
}

extension ArtworkEditorViewController: PHPickerViewControllerDelegate {

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider else { return }
        expect(.elsewhere)
        provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] data, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                guard let data else { return self.giveUp(Self.unreadable) }
                self.load(data: data, source: String(localized: "Photo"))
            }
        }
    }
}

extension ArtworkEditorViewController: UIDocumentPickerDelegate {

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        guard let data = try? Data(contentsOf: url) else { return giveUp(Self.unreadable) }
        load(data: data, source: url.deletingPathExtension().lastPathComponent)
    }
}

extension ArtworkEditorViewController: UIDropInteractionDelegate {

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        session.canLoadObjects(ofClass: UIImage.self)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        UIDropProposal(operation: .copy)
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        session.loadObjects(ofClass: UIImage.self) { [weak self] items in
            guard let image = items.first as? UIImage else { return }
            DispatchQueue.main.async {
                self?.adopt(Self.downsampled(image), source: String(localized: "Dropped image"))
            }
        }
    }
}

#if DEBUG
extension ArtworkEditorViewController {

    var debugCrop: ArtworkCropView { cropView }

    var debugOnline: OnlineCoverSection { online }

    var debugInfo: String { infoLabel.text ?? "" }

    var debugSaveEnabled: Bool { saveButton.isEnabled }

    /// Hands bytes to the sheet through the same decode the photo picker's
    /// result goes through.
    func debugLoad(_ data: Data, source: String) {
        load(data: data, source: source)
    }

    /// Asks the catalogs for `words` and brings what they find into view.
    func debugSearchOnline(_ words: String) {
        loadViewIfNeeded()
        online.debugSearch(words)
        view.layoutIfNeeded()
        scrollView.scrollRectToVisible(scrollView.convert(online.bounds, from: online), animated: false)
    }

    func debugSave() {
        save()
    }
}
#endif
