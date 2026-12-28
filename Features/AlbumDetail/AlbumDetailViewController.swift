import FlaccyCore
import UIKit

final class AlbumDetailViewController: UIViewController, SonglinkShareable, CoverZoomPage {

    /// The album as the page lists it: each song once under Clean Library.
    let album: Album
    /// Every copy the album holds, for the actions that reach all of them: deleting the files and downloading.
    let fullAlbum: Album
    let audioPlayer: AudioPlaying
    var tableView: UITableView!
    var keyboardFocus: ListKeyboardFocus?
    var dataSource: UITableViewDiffableDataSource<Int, Track>!
    var discSections: [DiscSection<Track>] = []
    let backdropView = AmbientPaletteBackdropView()
    let artworkCard = UIView()
    let artworkView = CoverImageView()
    let titleLabel = WholeWordLabel()
    var accentColor: UIColor = .white
    let chipsStack = UIStackView()
    var chipsRow: SidewaysRow!
    var shownGenre: String?
    let infoStack = UIStackView()
    var actionRow = UIView()
    let headerColumn = UIScrollView()
    var headerLayoutConstraints: [NSLayoutConstraint] = []
    var appliedHeaderStyle: AdaptiveLayout.DetailHeaderStyle?
    var appliedHeaderSize: CGSize = .zero
    var appliedHeaderFold: ClosedRange<CGFloat>?
    var tableLeading: NSLayoutConstraint!
    var tableColumnLeading: NSLayoutConstraint!
    let playCountLabel = UILabel()
    let metaLabel = UILabel()
    let sizeLabel = UILabel()
    var enrichmentTask: Task<Void, Never>?
    var metadataTask: Task<Void, Never>?
    var playCountTask: Task<Void, Never>?
    let impactLight = UIImpactFeedbackGenerator(style: .light)
    let impactMedium = UIImpactFeedbackGenerator(style: .medium)
    var barFoot: BarFoot?

    init(album: Album, audioPlayer: AudioPlaying = AudioPlayer.shared) {
        self.album = CleanLibrarySetting.eachSongOnce(in: album)
        self.fullAlbum = album
        self.audioPlayer = audioPlayer
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var keyCommands: [UIKeyCommand]? {
        (super.keyCommands ?? []) + ListKeyboardFocus.keyCommands(action: #selector(keyboardFocusCommand(_:)))
    }

    @objc private func keyboardFocusCommand(_ command: UIKeyCommand) {
        keyboardFocus?.handle(command)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .black
        navigationItem.largeTitleDisplayMode = .never
        setupBackdrop()
        setupTableView()
        keyboardFocus = ListKeyboardFocus(tableView: tableView)
        configureDataSource()
        applySnapshot()
        setupOverflowMenu()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.view.setNeedsLayout()
        }

        NotificationCenter.default.addObserver(self, selector: #selector(playbackChanged), name: AudioPlayer.trackDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(playbackChanged), name: AudioPlayer.playbackStateDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(lovedChanged), name: LovedTracksService.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(artworkChanged(_:)), name: AlbumArtworkCache.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(tracksRevised), name: Library.tracksRevised, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(tracksRevised), name: RemoteAvailability.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(historyDidChange), name: ListenHistorySync.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(trackInfoChanged(_:)), name: TrackInfoService.didChange, object: nil)
        loadEnrichment()
        repairMetadataIfNeeded()
    }

    var zoomLanding: UIView { artworkView }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        setBarsDark(true)
        applyBarFoot()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setBarsDark(false)
    }

    deinit {
        enrichmentTask?.cancel()
        metadataTask?.cancel()
        playCountTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    func setupOverflowMenu() {
        let album = self.fullAlbum
        let localTracks = album.tracks.filter { $0.remoteSong == nil }
        let delete = UIAction(title: String(localized: "Delete from Library"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
            guard let self else { return }
            TrackContextMenu.confirmDelete(
                title: String(localized: "Delete \u{201C}\(album.title)\u{201D}?"),
                message: String(localized: "All \(localTracks.count) tracks will be removed from this device."),
                in: self
            ) { [weak self] in
                Task { @MainActor in
                    let navigationController = self?.navigationController
                    navigationController?.popViewController(animated: true)
                    await Library.shared.deleteTracks(localTracks)
                    if let navView = navigationController?.view {
                        ToastView.show(String(localized: "Deleted \(album.title)"), in: navView, style: .info)
                    }
                }
            }
        }
        var sections: [UIMenuElement] = [UIMenu(options: .displayInline, children: [getInfoAction(), editArtworkAction(), albumVolumeEntry()])]
        if let download = RemoteDownloadActions.standingEntry(for: album.tracks, in: self) {
            sections.append(UIMenu(options: .displayInline, children: [download]))
        }
        if !localTracks.isEmpty { sections.append(UIMenu(options: .displayInline, children: [delete])) }
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "ellipsis.circle"),
            menu: UIMenu(children: sections)
        )
    }

    /// Built each time the menu opens, so it shows the level the album has then.
    private func albumVolumeEntry() -> UIMenuElement {
        UIDeferredMenuElement.uncached { [weak self] completion in
            completion(self.map { [AlbumContextMenu.volumeAction(for: $0.fullAlbum, in: $0)] } ?? [])
        }
    }

    func getInfoAction() -> UIAction {
        UIAction(title: TrackInfoCopy.menuTitle, image: UIImage(systemName: "info.circle")) { [weak self] _ in
            guard let self else { return }
            TrackInfoViewController.present(tracks: self.fullAlbum.tracks, album: self.album, from: self)
        }
    }

    /// Opens the album that holds this page's songs once Get Info has changed any of them, since an album page shows
    /// one fixed release: a new title, credit, order, year or genre is a different page.
    @objc func trackInfoChanged(_ notification: Notification) {
        guard let urls = notification.userInfo?[TrackInfoService.urlsKey] as? Set<URL>,
              fullAlbum.tracks.contains(where: { urls.contains($0.fileURL) }),
              let navigation = navigationController,
              let index = navigation.viewControllers.firstIndex(of: self)
        else { return }
        guard let updated = TrackInfoService.album(holdingMostOf: fullAlbum.tracks) else {
            if navigation.topViewController === self { navigation.popViewController(animated: true) }
            return
        }
        var stack = navigation.viewControllers
        stack[index] = AlbumDetailViewController(album: updated, audioPlayer: audioPlayer)
        navigation.setViewControllers(stack, animated: false)
    }

    func editArtworkAction() -> UIAction {
        UIAction(title: ArtworkEditorViewController.menuTitle, image: UIImage(systemName: "photo")) { [weak self] _ in
            self?.presentArtworkEditor()
        }
    }

    func presentArtworkEditor() {
        ArtworkEditorViewController.edit(ArtworkSubject(album: album), from: self)
    }

    @objc private func artworkChanged(_ notification: Notification) {
        guard CoverChange(notification).concerns(album.title) else { return }
        AlbumArtworkCache.shared.loadArtwork(forAlbum: album.title, artist: album.artist) { [weak self] image in
            guard let self else { return }
            guard let image else {
                self.artworkView.contentMode = .center
                self.artworkView.image = UIImage(systemName: "music.note")
                self.applyPalette(from: nil, animated: true)
                return
            }
            UIView.transition(with: self.artworkView, duration: 0.3, options: .transitionCrossDissolve) {
                self.artworkView.contentMode = .scaleAspectFill
                self.artworkView.image = image
            }
            self.applyPalette(from: image, animated: true)
        }
    }

    @objc func playbackChanged() {
        reconfigureAllRows()
    }

    @objc func lovedChanged() {
        reconfigureAllRows()
    }

    @objc func tracksRevised() {
        reconfigureAllRows()
    }

    func reconfigureAllRows() {
        guard let dataSource else { return }
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    func setupBackdrop() {
        backdropView.frame = view.bounds
        view.addSubview(backdropView)
        applyPalette(from: resolvedArtwork(), animated: false)
    }

    /// The sharpest cover already in memory: the full one, else the small one the list the page was opened from shows,
    /// so the page opens on its cover and in its colours instead of on a music note.
    func resolvedArtwork() -> UIImage? {
        album.artwork
            ?? AlbumArtworkCache.shared.artwork(forAlbum: album.title, artist: album.artist)
            ?? AlbumArtworkCache.shared.thumbnail(forAlbum: album.title, artist: album.artist)
    }

    func applyPalette(from artwork: UIImage?, animated: Bool) {
        let cacheKey = "\(album.title)\0\(album.artist)"
        ArtworkPaletteExtractor.palette(for: artwork, cacheKey: cacheKey, fallbackSeed: album.id) { [weak self] palette in
            guard let self else { return }
            self.backdropView.apply(palette, animated: animated)
            self.accentColor = Self.readableAccent(from: palette)
            self.refreshDiscHeaderAccents()
            self.playbackChanged()
        }
    }

    /// Lifts the dominant palette color to a bright, low-saturation tint so
    /// now-playing rows stay legible against the dark backdrop.
    static func readableAccent(from palette: ArtworkPalette) -> UIColor {
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        palette.dominant.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return UIColor(hue: hue, saturation: min(saturation, 0.5), brightness: max(brightness, 0.9), alpha: 1)
    }

    func setupTableView() {
        tableView = UITableView(frame: .zero, style: .plain)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.delegate = self
        if DeviceKind.isPad { tableView.dragDelegate = self }
        tableView.separatorStyle = .none
        tableView.backgroundColor = .clear
        tableView.indicatorStyle = .white
        tableView.sectionHeaderHeight = UITableView.automaticDimension
        tableView.estimatedSectionHeaderHeight = 44
        tableView.sectionHeaderTopPadding = 0
        tableView.register(AlbumTrackCell.self, forCellReuseIdentifier: AlbumTrackCell.reuseID)
        buildHeaderComponents()
        tableView.tableFooterView = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: 32))
        view.addSubview(tableView)

        tableLeading = tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        tableColumnLeading = tableView.leadingAnchor.constraint(equalTo: headerColumn.trailingAnchor)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableLeading,
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    func configureDataSource() {
        dataSource = UITableViewDiffableDataSource<Int, Track>(tableView: tableView) {
            [weak self] tableView, indexPath, track in
            let cell = tableView.dequeueReusableCell(withIdentifier: AlbumTrackCell.reuseID, for: indexPath) as! AlbumTrackCell
            guard let self else { return cell }
            let isCurrent = self.audioPlayer.currentTrack?.fileURL == track.fileURL
            cell.configure(
                with: track,
                index: indexPath.row,
                isCurrent: isCurrent,
                isPlaying: isCurrent && self.audioPlayer.isPlaying,
                loved: LovedTracksService.shared.isLoved(track: track),
                accent: self.accentColor
            )
            cell.onToggleLove = { [weak self] in self?.toggleLove(track) }
            return cell
        }
        dataSource.defaultRowAnimation = .fade
    }

    func applySnapshot() {
        discSections = TrackOrdering.sections(
            album.tracks,
            number: { $0.trackNumber },
            path: { LibraryPaths.relativePath(of: $0.fileURL) },
            disc: { $0.discNumber }
        ) ?? [DiscSection(label: "", items: album.tracks)]
        var snapshot = NSDiffableDataSourceSnapshot<Int, Track>()
        for (index, section) in discSections.enumerated() {
            snapshot.appendSections([index])
            snapshot.appendItems(section.items, toSection: index)
        }
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    func refreshDiscHeaderAccents() {
        for index in discSections.indices {
            (tableView.headerView(forSection: index) as? DiscSectionHeaderView)?.accent = accentColor
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        backdropView.frame = view.bounds
        artworkCard.layer.shadowPath = UIBezierPath(
            roundedRect: artworkCard.bounds, cornerRadius: 16
        ).cgPath
        applyHeaderStyle()
        sizeHeaderToFit()
        updateBarTitle()
    }

    /// The navigation bar names the album once its big title has scrolled away. Beside the tracks the big one stays where it is.
    func updateBarTitle() {
        let hidden = appliedHeaderStyle == .sideBySide ? 0 : titleVisibility(behind: titleLabel, in: tableView)
        navigationItem.setFittingTitle(album.title, visibility: hidden)
    }

    func playTapped() {
        impactMedium.impactOccurred()
        audioPlayer.play(album.tracks, startingAt: 0)
    }

    func shuffleTapped() {
        impactMedium.impactOccurred()
        var shuffled = album.tracks
        shuffled.shuffle()
        audioPlayer.play(shuffled, startingAt: 0)
    }

    func addAlbumToQueue() {
        for track in album.tracks {
            AudioPlayer.shared.addToQueue(track)
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        ToastView.show(String(localized: "Added \(album.tracks.count) tracks to queue"), in: view, style: .info)
    }

    func toggleLove(_ track: Track) {
        impactLight.impactOccurred()
        Task { _ = await LovedTracksService.shared.toggleLove(track: track) }
    }

    func artistTapped() {
        impactLight.impactOccurred()
        navigationController?.pushViewController(ArtistDetailViewController(artist: album.artist), animated: true)
    }
}
