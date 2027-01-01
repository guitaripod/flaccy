import FlaccyCore
import FlaccyEngine
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// The half-height sheet that changes what stands behind Now Playing. It opens on pictures of the artist playing, a tap puts
/// one behind the player above it at once, and there is nothing to save.
final class PlayerBackdropViewController: UIViewController {

    private nonisolated enum Item: Hashable, Sendable {
        case automatic
        case colors
        case photos
        case motion
        case picture(BackdropPicture.ID)
        case placeholder(Int)
    }

    private nonisolated enum Section: Int, Hashable, Sendable {
        case ways
        case motion
        case pictures
    }

    private static let popoverSize = CGSize(width: 420, height: 600)
    private static let leastTileWidth: CGFloat = 104
    private static let tileShape: CGFloat = 1.4
    private static let wayHeight: CGFloat = 72
    private static let motionHeight: CGFloat = 52
    private static let gap: CGFloat = 10
    private static let side: CGFloat = 20
    private static let blanks = 6

    static func present(for subject: BackdropSubject, artistPhoto: UIImage?, from presenter: UIViewController, source: UIView) {
        let controller = PlayerBackdropViewController(subject: subject, artistPhoto: artistPhoto)
        controller.overrideUserInterfaceStyle = .dark
        if presenter.traitCollection.horizontalSizeClass == .regular {
            controller.modalPresentationStyle = .popover
            controller.preferredContentSize = popoverSize
            controller.popoverPresentationController?.sourceView = source
            controller.popoverPresentationController?.sourceRect = source.bounds
            controller.popoverPresentationController.map { shapeSheet($0.adaptiveSheetPresentationController) }
        } else {
            controller.modalPresentationStyle = .pageSheet
            controller.sheetPresentationController.map(shapeSheet)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        presenter.present(controller, animated: true)
    }

    /// The player above the half sheet is not dimmed, since it is the preview.
    private static func shapeSheet(_ sheet: UISheetPresentationController) {
        sheet.opensAtHalf()
        sheet.largestUndimmedDetentIdentifier = .init("half")
        sheet.prefersGrabberVisible = true
        sheet.preferredCornerRadius = 38
        sheet.prefersScrollingExpandsWhenScrolledToEdge = false
    }

    private var store: PlayerBackdropStore { .shared }
    private var subject: BackdropSubject
    private var artistPhoto: UIImage?
    private let session = BackdropSearchSession()
    private var worn = PlayerBackdropStore.Worn.automatic
    private var scope: BackdropScope

    private let scopeButton = UIButton(configuration: .plain())
    private let searchField = UISearchTextField()
    private lazy var tiles = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
    private lazy var dataSource = makeDataSource()
    private let message = UILabel()
    private let retryButton = UIButton(configuration: .gray())
    private lazy var messageStack = UIStackView(arrangedSubviews: [message, retryButton])
    private let slider = UISlider()
    private let creditButton = UIButton(configuration: .plain())
    private lazy var footer = UIStackView(arrangedSubviews: [slider, creditButton])
    private let selection = UISelectionFeedbackGenerator()
    private lazy var motionSwitch = PlayerWaterSetting.makeSwitch()

    private init(subject: BackdropSubject, artistPhoto: UIImage?) {
        self.subject = subject
        self.artistPhoto = artistPhoto
        scope = subject.scopes.contains(.artist) ? .artist : .everything
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .flaccyGroupedBackground
        view.accessibilityIdentifier = "playerBackdrop.sheet"
        build()
        NotificationCenter.default.addObserver(self, selector: #selector(wornDidChange), name: PlayerBackdropStore.didChange, object: nil)
        session.onChange = { [weak self] in self?.refresh() }
        readWorn(adoptsScope: true)
        search()
    }

    /// The next song has begun above the sheet, so what is picked now is meant for that one. Words the person typed stay.
    func follow(_ new: BackdropSubject) {
        let showsArtist = words == subject.artist
        let isSameArtist = new.artist == subject.artist
        subject = new
        if !new.scopes.contains(scope) { scope = .everything }
        if !isSameArtist {
            artistPhoto = nil
            if showsArtist {
                searchField.text = new.artist
                search()
            }
        }
        showScope()
        readWorn(adoptsScope: true)
    }

    /// The artist's photo often comes after the song.
    func show(artistPhoto photo: UIImage?) {
        guard artistPhoto !== photo else { return }
        artistPhoto = photo
        refresh()
    }

    private func build() {
        let title = WholeWordLabel()
        title.text = PlayerBackdropCopy.title
        title.font = .scaled(.title3, size: 20, weight: .bold)
        title.numberOfLines = 2
        title.accessibilityTraits = .header
        configureScopeButton()
        configureSearchField()
        configureMessage()
        configureFooter()
        tiles.backgroundColor = .clear
        tiles.delegate = self
        tiles.keyboardDismissMode = .onDrag
        tiles.contentInset.bottom = Self.side

        let head = UIStackView(arrangedSubviews: [title, scopeButton])
        head.axis = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .vertical : .horizontal
        head.alignment = head.axis == .vertical ? .leading : .center
        head.spacing = 12
        let stack = UIStackView(arrangedSubviews: [head, searchField, tiles, footer])
        stack.axis = .vertical
        stack.spacing = 14
        for part in [stack, messageStack] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
        }
        view.keyboardLayoutGuide.usesBottomSafeArea = false
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: guide.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: Self.side),
            stack.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -Self.side),
            stack.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            searchField.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
            messageStack.leadingAnchor.constraint(equalTo: tiles.leadingAnchor),
            messageStack.trailingAnchor.constraint(equalTo: tiles.trailingAnchor),
            messageStack.bottomAnchor.constraint(equalTo: tiles.bottomAnchor, constant: -44),
        ])
    }

    private func configureScopeButton() {
        scopeButton.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 0, bottom: 10, trailing: 0)
        scopeButton.configuration?.image = UIImage(systemName: "chevron.up.chevron.down")
        scopeButton.configuration?.preferredSymbolConfigurationForImage = .init(pointSize: 11, weight: .semibold)
        scopeButton.configuration?.imagePlacement = .trailing
        scopeButton.configuration?.imagePadding = 6
        scopeButton.configuration?.titleLineBreakMode = .byTruncatingTail
        scopeButton.contentHorizontalAlignment = .trailing
        scopeButton.showsMenuAsPrimaryAction = true
        scopeButton.accessibilityLabel = PlayerBackdropCopy.scopeTitle
        scopeButton.accessibilityIdentifier = "playerBackdrop.scope"
        showScope()
    }

    private func showScope() {
        let name = PlayerBackdropCopy.name(of: scope, for: subject)
        scopeButton.configuration?.attributedTitle = AttributedString(name, attributes: AttributeContainer([
            .font: UIFont.scaled(.subheadline, size: 15, weight: .medium),
        ]))
        scopeButton.accessibilityValue = name
        scopeButton.menu = UIMenu(title: PlayerBackdropCopy.scopeTitle, options: .singleSelection, children: subject.scopes.map { scope in
            UIAction(
                title: PlayerBackdropCopy.name(of: scope, for: subject),
                image: UIImage(systemName: PlayerBackdropCopy.symbol(of: scope)),
                state: scope == self.scope ? .on : .off
            ) { [weak self] _ in self?.choose(scope) }
        })
    }

    /// What stands behind the player now is shown for the new scope instead, so the menu can be used before or after a pick.
    private func choose(_ new: BackdropScope) {
        selection.selectionChanged()
        let old = scope
        scope = new
        showScope()
        guard let choice = worn.choice, choice.kind != .automatic, choice.scope == old, new != old else { return }
        store.move(from: old, to: new, of: subject)
    }

    private func configureSearchField() {
        searchField.text = subject.artist
        searchField.placeholder = PlayerBackdropCopy.search
        searchField.accessibilityLabel = PlayerBackdropCopy.search
        searchField.accessibilityIdentifier = "playerBackdrop.search"
        searchField.font = .scaled(.body, size: 17, weight: .regular)
        searchField.adjustsFontForContentSizeCategory = true
        searchField.returnKeyType = .search
        searchField.autocorrectionType = .no
        searchField.addAction(UIAction { [weak self] _ in self?.submit() }, for: .primaryActionTriggered)
    }

    private func submit() {
        searchField.resignFirstResponder()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if words.isEmpty { searchField.text = subject.artist }
        tiles.setContentOffset(CGPoint(x: 0, y: -tiles.adjustedContentInset.top), animated: false)
        search()
    }

    private var words: String { (searchField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    private func search() {
        guard !words.isEmpty else { return refresh() }
        session.start(words, artist: words == subject.artist ? subject.artist : nil)
    }

    private func configureMessage() {
        message.font = .scaled(.footnote, size: 13, weight: .regular)
        message.textColor = .flaccySecondaryLabel
        message.textAlignment = .center
        message.numberOfLines = 0
        retryButton.configuration?.title = String(localized: "Try Again")
        retryButton.configuration?.cornerStyle = .capsule
        retryButton.addAction(UIAction { [weak self] _ in self?.submit() }, for: .touchUpInside)
        messageStack.axis = .vertical
        messageStack.alignment = .center
        messageStack.spacing = 12
        messageStack.isHidden = true
    }

    private func configureFooter() {
        slider.maximumValue = 100
        slider.minimumValueImage = UIImage(systemName: "circle.dotted")
        slider.maximumValueImage = UIImage(systemName: "circle.fill")
        slider.accessibilityLabel = PlayerBackdropCopy.strength
        slider.accessibilityIdentifier = "playerBackdrop.strength"
        slider.addAction(UIAction { [weak self] _ in self?.slide(saves: false) }, for: .valueChanged)
        slider.addAction(UIAction { [weak self] _ in self?.slide(saves: true) }, for: [.touchUpInside, .touchUpOutside, .touchCancel])
        creditButton.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0)
        creditButton.configuration?.titleLineBreakMode = .byTruncatingTail
        creditButton.configuration?.baseForegroundColor = .flaccySecondaryLabel
        creditButton.accessibilityHint = PlayerBackdropCopy.opensPage
        creditButton.addAction(UIAction { [weak self] _ in
            guard let page = self?.worn.choice.flatMap({ URL(string: $0.page) }) else { return }
            UIApplication.shared.open(page)
        }, for: .touchUpInside)
        footer.axis = .vertical
        footer.spacing = 4
        footer.isLayoutMarginsRelativeArrangement = true
        footer.directionalLayoutMargins = .zero
        footer.isHidden = true
    }

    /// A step from VoiceOver moves the slider without a finger that lifts, so it is saved at once.
    private func slide(saves: Bool) {
        let lifts = saves || !slider.isTracking
        if lifts { selection.selectionChanged() }
        store.setStrength(Int(slider.value.rounded()), of: worn, for: subject, saves: lifts)
    }

    @objc private func wornDidChange() {
        readWorn(adoptsScope: false)
    }

    private func readWorn(adoptsScope: Bool) {
        Task { [weak self, store, subject] in
            let worn = await store.worn(for: subject)
            guard let self, self.subject == subject else { return }
            self.worn = worn
            if adoptsScope, let choice = worn.choice {
                scope = choice.scope
                showScope()
            }
            showFooter()
            refresh()
        }
    }

    private func showFooter() {
        let picture = worn.choice.flatMap { $0.kind == .picture ? $0 : nil }
        if let picture {
            if !slider.isTracking { slider.setValue(Float(picture.strength), animated: view.window != nil) }
            creditButton.isHidden = picture.credit.isEmpty
            creditButton.isUserInteractionEnabled = !picture.page.isEmpty
            creditButton.configuration?.attributedTitle = AttributedString(picture.credit, attributes: AttributeContainer([
                .font: UIFont.scaled(.caption1, size: 12, weight: .regular),
            ]))
        }
        guard footer.isHidden != (picture == nil) else { return }
        UIView.animate(withDuration: view.window == nil ? 0 : 0.25) {
            self.footer.isHidden = picture == nil
            self.view.layoutIfNeeded()
        }
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { section, environment in
            if section == Section.motion.rawValue { return Self.makeMotionRow() }
            let isWays = section == Section.ways.rawValue
            let width = environment.container.effectiveContentSize.width
            let fitting = max(Int((width + Self.gap) / (Self.leastTileWidth + Self.gap)), 2)
            let columns = isWays ? 3 : fitting
            let share = (width - CGFloat(columns - 1) * Self.gap) / CGFloat(columns)
            let height = isWays ? UIFontMetrics(forTextStyle: .caption1).scaledValue(for: Self.wayHeight) : (share * Self.tileShape).rounded()
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height)),
                repeatingSubitem: NSCollectionLayoutItem(
                    layoutSize: .init(widthDimension: .absolute(share), heightDimension: .fractionalHeight(1))
                ),
                count: columns
            )
            group.interItemSpacing = .fixed(Self.gap)
            let rows = NSCollectionLayoutSection(group: group)
            rows.interGroupSpacing = Self.gap
            rows.contentInsets.bottom = isWays ? Self.gap : 0
            return rows
        }
    }

    private static func makeMotionRow() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(motionHeight))
        let row = NSCollectionLayoutSection(group: .vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)]))
        row.contentInsets.bottom = gap
        return row
    }

    private func makeDataSource() -> UICollectionViewDiffableDataSource<Section, Item> {
        let tile = UICollectionView.CellRegistration<BackdropTileCell, Item> { [weak self] cell, _, item in
            self?.configure(cell, for: item)
        }
        let motion = UICollectionView.CellRegistration<BackdropMotionCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.configure(with: motionSwitch)
        }
        return UICollectionViewDiffableDataSource(collectionView: tiles) { tiles, indexPath, item in
            item == .motion
                ? tiles.dequeueConfiguredReusableCell(using: motion, for: indexPath, item: item)
                : tiles.dequeueConfiguredReusableCell(using: tile, for: indexPath, item: item)
        }
    }

    private func configure(_ cell: BackdropTileCell, for item: Item) {
        let isSelected = item == wornItem
        switch item {
        case .automatic:
            cell.configure(symbol: "wand.and.sparkles", title: PlayerBackdropCopy.automatic, image: artistPhoto, isSelected: isSelected)
        case .colors:
            cell.configure(symbol: "paintpalette", title: PlayerBackdropCopy.colors, image: nil, isSelected: isSelected)
        case .photos:
            cell.configure(symbol: "photo.on.rectangle", title: PlayerBackdropCopy.photos, image: ownPicture, isSelected: isSelected)
        case .picture(let id):
            guard let picture = picture(id) else { return cell.configureAsPlaceholder() }
            cell.configure(picture, isSelected: isSelected) { [weak self] in self?.session.drop(id) }
        case .placeholder:
            cell.configureAsPlaceholder()
        case .motion:
            break
        }
    }

    private func picture(_ id: BackdropPicture.ID) -> BackdropPicture? {
        session.pictures.first { $0.id == id }
    }

    /// The person's own picture, which came from no page.
    private var ownPicture: UIImage? {
        guard case .picture(let image, _) = worn.scene, worn.choice?.credit.isEmpty == true else { return nil }
        return image
    }

    /// The tile that wears the ring; none when a picture from another search is behind the player.
    private var wornItem: Item? {
        guard let choice = worn.choice else { return .automatic }
        switch choice.kind {
        case .automatic: return .automatic
        case .colors: return .colors
        case .picture:
            guard !choice.credit.isEmpty else { return .photos }
            return session.pictures.first { $0.page == choice.page }.map { .picture($0.id) }
        }
    }

    private func refresh() {
        let pictures = session.pictures.map { Item.picture($0.id) }
        let blanks = session.status == .searching && !words.isEmpty ? max(0, Self.blanks - pictures.count) : 0
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.ways, .motion, .pictures])
        snapshot.appendItems([.automatic, .colors, .photos], toSection: .ways)
        if !UIAccessibility.isReduceMotionEnabled { snapshot.appendItems([.motion], toSection: .motion) }
        snapshot.appendItems(pictures + (0..<blanks).map(Item.placeholder), toSection: .pictures)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter(Set(dataSource.snapshot().itemIdentifiers).contains))
        dataSource.apply(snapshot, animatingDifferences: view.window != nil && !UIAccessibility.isReduceMotionEnabled)
        showMessage()
    }

    private func showMessage() {
        let text = switch session.status {
        case .nothing: PlayerBackdropCopy.nothing
        case .unreachable: PlayerBackdropCopy.unreachable
        case .searching, .found: String?.none
        }
        guard text != message.text || messageStack.isHidden != (text == nil) else { return }
        message.text = text
        messageStack.isHidden = text == nil
        retryButton.isHidden = session.status != .unreachable
        if let text { UIAccessibility.post(notification: .announcement, argument: text) }
    }

    private func presentPhotoPicker() {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        present(picker, animated: true)
    }

    private var strength: Int {
        worn.choice.flatMap { $0.kind == .picture ? $0.strength : nil } ?? BackdropChoice.standardStrength
    }
}

extension PlayerBackdropViewController: UICollectionViewDelegate {

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .placeholder, .motion: false
        default: true
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .automatic:
            selection.selectionChanged()
            store.useAutomatic(scope: scope, of: subject)
        case .colors:
            selection.selectionChanged()
            store.useColors(scope: scope, of: subject)
        case .photos:
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            presentPhotoPicker()
        case .picture(let id):
            guard let picture = picture(id), let thumbnail = BackdropTileCell.thumbnail(of: picture) else { return }
            selection.selectionChanged()
            store.pick(picture, thumbnail: thumbnail, scope: scope, strength: strength, of: subject)
        case .placeholder, .motion:
            break
        }
    }
}

extension PlayerBackdropViewController: PHPickerViewControllerDelegate {

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider else { return }
        let (scope, strength, subject, store) = (scope, strength, subject, store)
        provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
            Task { @MainActor in
                await store.use(data ?? Data(), scope: scope, strength: strength, of: subject)
            }
        }
    }
}

#if DEBUG
extension PlayerBackdropViewController {

    /// Searches as typing would, and puts the picture at `pick` behind the player once its tile is loaded, for a capture.
    func debugSearch(_ words: String?, pick: Int?) {
        if let words {
            searchField.text = words
            submit()
        }
        guard let pick else { return }
        Task { [weak self] in
            for _ in 0..<60 {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self else { return }
                guard session.pictures.indices.contains(pick), session.status == .found else { continue }
                let picture = session.pictures[pick]
                guard let thumbnail = BackdropTileCell.thumbnail(of: picture) else { continue }
                return store.pick(picture, thumbnail: thumbnail, scope: scope, strength: strength, of: subject)
            }
        }
    }
}
#endif
