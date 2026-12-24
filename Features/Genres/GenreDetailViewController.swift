import FlaccyCore
import MidgarCore
import UIKit

/// A genre's page on the iPhone and iPad: a mosaic of its biggest albums, its
/// name and size, Play and Shuffle, its albums as a grid and its songs as a
/// list. It follows the library, so an album retagged into or out of the genre
/// lands on the page as it happens, and the page closes once no album carries
/// the genre any more.
final class GenreDetailViewController: UIViewController, SonglinkShareable {

    nonisolated enum Section: Int, Hashable, Sendable {
        case header, albums, songs

        var title: String? {
            switch self {
            case .header: nil
            case .albums: String(localized: "Albums")
            case .songs: String(localized: "Songs")
            }
        }
    }

    nonisolated enum Item: Hashable, Sendable {
        case header
        case album(Album)
        case song(URL)
    }

    let genreKey: String
    private(set) var name: String
    private(set) var albums: [Album] = []
    private(set) var tracks: [Track] = []
    private var tracksByURL: [URL: Track] = [:]
    private var collectionView: FoldAwareCollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var headerCovers: [GenreItem.Cover]?
    private var artworkObserver: ArtworkChangeObserver?
    private var coverGeneration = 0
    private var covers: [UIImage] = []
    private var restingRoom = RestingRoom()
    private var coverSide = AdaptiveLayout.stackedCoverMinimumSide
    private let impactLight = UIImpactFeedbackGenerator(style: .light)

    init(genreKey: String, name: String) {
        self.genreKey = genreKey
        self.name = name
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .flaccyBackground
        navigationItem.largeTitleDisplayMode = .never
        setupCollectionView()
        configureDataSource()
        reload()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(libraryChanged), name: Library.didUpdateNotification, object: nil)
        center.addObserver(self, selector: #selector(libraryChanged), name: Library.tracksRevised, object: nil)
        center.addObserver(self, selector: #selector(libraryChanged), name: SongVersions.didChange, object: nil)
        center.addObserver(self, selector: #selector(playbackChanged), name: AudioPlayer.trackDidChange, object: nil)
        center.addObserver(self, selector: #selector(playbackChanged), name: AudioPlayer.playbackStateDidChange, object: nil)
        artworkObserver = ArtworkChangeObserver { [weak self] in self?.coverChanged($0) }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            DispatchQueue.main.async { self.refreshSongRows() }
        }
        MidgarLog.info("Genre page opened: \(name), \(albums.count) albums, \(tracks.count) songs", category: .ui)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// Reads the genre's albums from the library as it stands now and redraws
    /// the page; a genre no album carries any more closes it.
    private func reload() {
        guard let genre = LibraryGenres.genre(key: genreKey, in: Library.shared.albums) else {
            albums = []
            tracks = []
            vanished()
            return
        }
        name = genre.item.name
        title = name
        updateBarTitle()
        albums = genre.albums
        tracks = LibraryGenres.tracks(of: albums)
        tracksByURL = Dictionary(tracks.map { ($0.fileURL, $0) }, uniquingKeysWith: { first, _ in first })
        applySnapshot()
        loadCovers(genre.item.covers)
    }

    private var header: GenreHeaderCell? {
        collectionView.cellForItem(at: IndexPath(item: 0, section: 0)) as? GenreHeaderCell
    }

    /// The navigation bar names the genre once its big name has scrolled away.
    private func updateBarTitle() {
        navigationItem.setFittingTitle(name, visibility: titleVisibility(behind: header?.nameLabel, in: collectionView))
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        coverSide = AdaptiveLayout.stackedCoverSide(in: restingRoom.room(of: view))
        header?.coverSide = coverSide
        updateBarTitle()
    }

    @objc private func libraryChanged() {
        reload()
    }

    @objc private func playbackChanged() {
        refreshSongRows()
    }

    /// Sets the songs' rows up again for the song that plays and the text size they are in.
    private func refreshSongRows() {
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers(inSection: .songs))
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    /// Puts the header's mosaic together again when it shows a cover that was found or changed; every other cover on the page
    /// follows its own album.
    private func coverChanged(_ change: CoverChange) {
        guard let shown = headerCovers, shown.contains(where: { change.concerns($0.title) }) else { return }
        headerCovers = nil
        loadCovers(shown)
    }

    private func vanished() {
        guard let navigation = navigationController, navigation.viewControllers.contains(self),
              navigation.viewControllers.first !== self else { return }
        if navigation.topViewController === self {
            navigation.popViewController(animated: true)
        } else {
            navigation.viewControllers.removeAll { $0 === self }
        }
    }

    func play(shuffled: Bool) {
        guard !tracks.isEmpty else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        AudioPlayer.shared.play(shuffled ? tracks.shuffled() : tracks, startingAt: 0)
    }

    private func setupCollectionView() {
        collectionView = FoldAwareCollectionView(frame: .zero, collectionViewLayout: createLayout())
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.delegate = self
        collectionView.backgroundColor = .clear
        collectionView.accessibilityIdentifier = "genre.page"
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func createLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            guard let self, let section = self.dataSource?.sectionIdentifier(for: index) else { return nil }
            switch section {
            case .header:
                let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(420))
                let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
                let layoutSection = NSCollectionLayoutSection(group: group)
                layoutSection.contentInsetsReference = .safeArea
                let trailing = self.collectionView.leadingPageTrailingInset(leading: 24, trailing: 24)
                layoutSection.contentInsets = NSDirectionalEdgeInsets(top: 20, leading: 24, bottom: 8, trailing: trailing)
                return layoutSection
            case .albums:
                return self.albumsSection(environment: environment)
            case .songs:
                var config = UICollectionLayoutListConfiguration(appearance: .plain)
                config.showsSeparators = true
                config.backgroundColor = .clear
                config.headerMode = .supplementary
                let layoutSection = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
                layoutSection.contentInsetsReference = .safeArea
                layoutSection.contentInsets.leading = 4
                layoutSection.contentInsets.bottom = 24
                return layoutSection
            }
        }
    }

    private func albumsSection(environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let insets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 20, trailing: 16)
        if let grid = collectionView.foldGrid(leading: 16, trailing: 16, columnsForSide: AdaptiveLayout.shelfColumns(forWidth:)) {
            let layoutSection = NSCollectionLayoutSection.foldGrid(grid, spacing: 12, rowSpacing: 16, height: .estimated(240), insets: insets)
            layoutSection.boundarySupplementaryItems = [Self.sectionHeaderItem()]
            return layoutSection
        }
        let columns = AdaptiveLayout.shelfColumns(forWidth: environment.container.effectiveContentSize.width)
        let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1 / CGFloat(columns)), heightDimension: .estimated(240)
        ))
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(240)),
            repeatingSubitem: item, count: columns
        )
        group.interItemSpacing = .fixed(12)
        let layoutSection = NSCollectionLayoutSection(group: group)
        layoutSection.interGroupSpacing = 16
        layoutSection.contentInsetsReference = .safeArea
        layoutSection.contentInsets = insets
        layoutSection.boundarySupplementaryItems = [Self.sectionHeaderItem()]
        return layoutSection
    }

    private static func sectionHeaderItem() -> NSCollectionLayoutBoundarySupplementaryItem {
        NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(32)),
            elementKind: UICollectionView.elementKindSectionHeader,
            alignment: .top
        )
    }

    private func configureDataSource() {
        let headerRegistration = UICollectionView.CellRegistration<GenreHeaderCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.configure(
                name: self.name,
                size: GenreCopy.size(albums: self.albums.count, songs: self.tracks.count),
                covers: self.covers
            )
            cell.coverSide = self.coverSide
            cell.onPlay = { [weak self] in self?.play(shuffled: false) }
            cell.onShuffle = { [weak self] in self?.play(shuffled: true) }
        }
        let albumRegistration = UICollectionView.CellRegistration<AlbumCell, Album> { cell, _, album in
            cell.configure(with: album)
        }
        let songRegistration = UICollectionView.CellRegistration<ListArtworkCell, URL> { [weak self] cell, _, url in
            guard let track = self?.tracksByURL[url] else { return }
            Self.configure(cell, with: track)
        }
        let sectionHeaderRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] header, _, indexPath in
            var config = UIListContentConfiguration.header()
            config.text = self?.dataSource.sectionIdentifier(for: indexPath.section)?.title
            config.textProperties.font = .scaled(.title3, size: 20, weight: .bold)
            config.textProperties.color = .flaccyLabel
            config.directionalLayoutMargins.leading = 4
            header.contentConfiguration = config
            header.backgroundConfiguration = .clear()
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .header:
                collectionView.dequeueConfiguredReusableCell(using: headerRegistration, for: indexPath, item: item)
            case .album(let album):
                collectionView.dequeueConfiguredReusableCell(using: albumRegistration, for: indexPath, item: album)
            case .song(let url):
                collectionView.dequeueConfiguredReusableCell(using: songRegistration, for: indexPath, item: url)
            }
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: sectionHeaderRegistration, for: indexPath)
        }
    }

    /// A song row: its cover, title, artist and album, the bars while it plays and its length.
    private static func configure(_ cell: ListArtworkCell, with track: Track) {
        let lines = cell.traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 2 : 1
        var content = UIListContentConfiguration.subtitleCell()
        content.text = track.title
        content.secondaryText = [track.artist, track.albumTitle].joinedByDots()
        content.textProperties.numberOfLines = lines
        content.secondaryTextProperties.numberOfLines = lines
        content.secondaryTextProperties.color = .flaccySecondaryLabel
        content.imageProperties.cornerRadius = ThemeShape.coverRadius(4, side: 44)
        cell.show(content, coverOf: (track.albumTitle, track.artist), standIn: "music.note")
        cell.contentView.alpha = track.isUnavailableOffline ? 0.45 : 1
        var accessories: [UICellAccessory] = []
        let player = AudioPlayer.shared
        if player.currentTrack?.fileURL == track.fileURL {
            let bars = UIImageView(image: UIImage(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill"))
            bars.tintColor = .tintColor
            bars.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote)
            accessories.append(.customView(configuration: .init(customView: bars, placement: .trailing())))
        }
        let length = UILabel()
        length.text = Self.duration(track.duration)
        length.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedDigitSystemFont(ofSize: 13, weight: .regular))
        length.adjustsFontForContentSizeCategory = true
        length.textColor = .flaccySecondaryLabel
        accessories.append(.customView(configuration: .init(customView: length, placement: .trailing(), reservedLayoutWidth: .actual)))
        cell.accessories = accessories
        cell.accessibilityLabel = "\(track.title), \(track.artist)"
    }

    private static func duration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func applySnapshot() {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.header])
        snapshot.appendItems([.header], toSection: .header)
        if !albums.isEmpty {
            snapshot.appendSections([.albums])
            snapshot.appendItems(albums.map { .album($0) }, toSection: .albums)
        }
        let urls = tracks.map(\.fileURL).reduce(into: (seen: Set<URL>(), list: [URL]())) { state, url in
            if state.seen.insert(url).inserted { state.list.append(url) }
        }.list
        if !urls.isEmpty {
            snapshot.appendSections([.songs])
            snapshot.appendItems(urls.map { .song($0) }, toSection: .songs)
        }
        let previous = Set(dataSource.snapshot().itemIdentifiers)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter(previous.contains))
        dataSource.apply(snapshot, animatingDifferences: !previous.isEmpty && !UIAccessibility.isReduceMotionEnabled)
    }

    /// Loads the mosaic's covers once per change of the albums it shows.
    private func loadCovers(_ wanted: [GenreItem.Cover]) {
        guard wanted != headerCovers else { return }
        headerCovers = wanted
        coverGeneration += 1
        let generation = coverGeneration
        var loaded = [Int: UIImage]()
        var remaining = wanted.count
        guard remaining > 0 else {
            showCovers([])
            return
        }
        for (index, cover) in wanted.enumerated() {
            AlbumArtworkCache.shared.loadThumbnail(forAlbum: cover.title, artist: cover.artist) { [weak self] image in
                guard let self, self.coverGeneration == generation else { return }
                if let image { loaded[index] = image }
                remaining -= 1
                if remaining == 0 { self.showCovers(wanted.indices.compactMap { loaded[$0] }) }
            }
        }
    }

    private func showCovers(_ images: [UIImage]) {
        covers = images
        var snapshot = dataSource.snapshot()
        guard snapshot.itemIdentifiers.contains(.header) else { return }
        snapshot.reconfigureItems([.header])
        dataSource.apply(snapshot, animatingDifferences: false)
    }
}

extension GenreDetailViewController: UICollectionViewDelegate {

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateBarTitle()
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        let item = dataSource.itemIdentifier(for: indexPath)
        switch item {
        case .album(let album):
            impactLight.impactOccurred()
            navigationController?.push(AlbumDetailViewController(album: album)) { [weak self] in
                self?.collectionView.zoomCover(at: item.flatMap { self?.dataSource.indexPath(for: $0) })
            }
        case .song(let url):
            guard let index = tracks.firstIndex(where: { $0.fileURL == url }) else { return }
            impactLight.impactOccurred()
            AudioPlayer.shared.play(tracks, startingAt: index)
        case .header, nil:
            break
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first else { return nil }
        switch dataSource.itemIdentifier(for: indexPath) {
        case .album(let album):
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                guard let self else { return nil }
                return AlbumContextMenu.build(for: album, in: self)
            }
        case .song(let url):
            guard let track = tracksByURL[url] else { return nil }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                guard let self else { return nil }
                return TrackContextMenu.build(
                    for: track, in: self,
                    push: { [weak self] controller in self?.navigationController?.pushViewController(controller, animated: true) },
                    context: TrackContextMenu.Context()
                )
            }
        case .header, nil:
            return nil
        }
    }
}

/// The top of a genre page: the mosaic of its biggest albums, an eyebrow, its
/// name and size, and Play and Shuffle.
final class GenreHeaderCell: UICollectionViewCell {

    var onPlay: (() -> Void)?
    var onShuffle: (() -> Void)?

    let nameLabel = UILabel()
    private let mosaicView = StackedArtworkMosaicView()
    private lazy var mosaicSide = mosaicView.widthAnchor.constraint(equalToConstant: AdaptiveLayout.stackedCoverMinimumSide)
    private let sizeLabel = UILabel()

    /// How large the mosaic is, which the page knows. The cell is measured again when it changes.
    var coverSide: CGFloat {
        get { mosaicSide.constant }
        set {
            guard mosaicSide.constant != newValue else { return }
            mosaicSide.constant = newValue
            invalidateIntrinsicContentSize()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        mosaicView.translatesAutoresizingMaskIntoConstraints = false
        mosaicView.artworkLabel = GenreCopy.artwork

        let eyebrowLabel = UILabel()
        eyebrowLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13, weight: .semibold))
        eyebrowLabel.adjustsFontForContentSizeCategory = true
        eyebrowLabel.textColor = .tintColor
        eyebrowLabel.text = GenreCopy.genre.localizedUppercase

        nameLabel.font = UIFontMetrics(forTextStyle: .title1).scaledFont(for: .systemFont(ofSize: 28, weight: .bold))
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.textColor = .flaccyLabel
        nameLabel.numberOfLines = 2
        nameLabel.textAlignment = .center
        nameLabel.accessibilityTraits = .header
        nameLabel.accessibilityIdentifier = "genre.name"

        sizeLabel.font = .preferredFont(forTextStyle: .subheadline)
        sizeLabel.adjustsFontForContentSizeCategory = true
        sizeLabel.textColor = .flaccySecondaryLabel
        sizeLabel.textAlignment = .center
        sizeLabel.accessibilityIdentifier = "genre.size"

        let info = UIStackView(arrangedSubviews: [eyebrowLabel, nameLabel, sizeLabel])
        info.axis = .vertical
        info.spacing = 4
        info.alignment = .center

        let play = Self.button(title: String(localized: "Play"), systemImage: "play.fill") { [weak self] in self?.onPlay?() }
        play.accessibilityIdentifier = "genre.play"
        let shuffle = Self.button(title: String(localized: "Shuffle"), systemImage: "shuffle") { [weak self] in self?.onShuffle?() }
        shuffle.accessibilityIdentifier = "genre.shuffle"
        let buttons = ButtonRow([GlassCapsule(hosting: play, height: 48), GlassCapsule(hosting: shuffle, height: 48)], spacing: 12)

        let main = UIStackView(arrangedSubviews: [mosaicView, info, buttons])
        main.axis = .vertical
        main.spacing = 18
        main.alignment = .center
        main.setCustomSpacing(20, after: info)
        main.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(main)

        let column = main.widthAnchor.constraint(lessThanOrEqualToConstant: 560)
        let fill = main.widthAnchor.constraint(equalTo: contentView.widthAnchor)
        fill.priority = .almostRequired
        mosaicSide.priority = .almostRequired
        NSLayoutConstraint.activate([
            main.topAnchor.constraint(equalTo: contentView.topAnchor),
            main.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            main.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            column, fill, mosaicSide,
            mosaicView.heightAnchor.constraint(equalTo: mosaicView.widthAnchor),
            info.widthAnchor.constraint(equalTo: main.widthAnchor),
            buttons.widthAnchor.constraint(equalTo: main.widthAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(name: String, size: String, covers: [UIImage]) {
        nameLabel.text = name
        sizeLabel.text = size
        mosaicView.setCovers(covers)
    }

    private static func button(title: String, systemImage: String, action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.image = UIImage(systemName: systemImage)
        configuration.imagePadding = 6
        configuration.baseForegroundColor = .flaccyLabel
        let button = WholeWordButton(configuration: configuration)
        button.titleFont = { .preferredFont(forTextStyle: .headline) }
        button.maximumContentSizeCategory = .accessibilityMedium
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }
}

/// The menu a genre opens on a long press in the Library: the whole genre to
/// play, shuffle, queue or keep in a playlist.
enum GenreContextMenu {

    static func build(name: String, tracks: [Track], in host: UIViewController) -> UIMenu {
        let play = UIAction(title: String(localized: "Play"), image: UIImage(systemName: "play.fill")) { _ in
            guard !tracks.isEmpty else { return }
            AudioPlayer.shared.play(tracks, startingAt: 0)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        let shuffle = UIAction(title: String(localized: "Shuffle"), image: UIImage(systemName: "shuffle")) { _ in
            guard !tracks.isEmpty else { return }
            AudioPlayer.shared.play(tracks.shuffled(), startingAt: 0)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        let playNext = UIAction(title: String(localized: "Play Next"), image: UIImage(systemName: "text.line.first.and.arrowtriangle.forward")) { _ in
            for track in tracks.reversed() { AudioPlayer.shared.insertNext(track) }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        let addToQueue = UIAction(title: String(localized: "Add to Queue"), image: UIImage(systemName: "text.append")) { _ in
            for track in tracks { AudioPlayer.shared.addToQueue(track) }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        let addToPlaylist = PlaylistWriter.addMenu(for: { tracks }, in: host)
        var entries: [UIMenuElement] = [play, shuffle, playNext, addToQueue, addToPlaylist]
        if let download = RemoteDownloadActions.action(for: tracks, in: host) {
            entries.append(UIMenu(options: .displayInline, children: [download]))
        }
        return UIMenu(title: name, children: entries)
    }
}
