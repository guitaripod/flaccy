import FlaccyCore
import UIKit

/// An artist's page, as deep as a film app's actor page: their photo set full-bleed under their name, who they are
/// and when they formed or were born, the songs the world and the person play most, the newest record and the
/// favourite, the person's own history with them year by year, every record by kind, the members with their
/// instruments and years, artists fans also like, and their story from Wikipedia with the facts and links around it.
final class ArtistDetailViewController: UIViewController, SonglinkShareable {

    let artistName: String
    let seedMBID: String?
    var library: ArtistPageLibrary
    var listening: ArtistListening?
    var songs = ArtistSongsState()
    var tags: [String] = []
    var similar: [String] = []
    var lastFMBio: String?
    var reach: (listeners: Int, plays: Int)?
    var record: ArtistProfileRecord?
    var shelf: ReleaseShelf = .all
    var storyExpanded = false
    var portraits: [String: URL] = [:]
    var portraitsAsked = false
    var photo: UIImage?
    var accent: UIColor = .white
    var loading: Task<Void, Never>?
    var photoTask: Task<Void, Never>?
    var patience: Task<Void, Never>?

    var collectionView: UICollectionView!
    var dataSource: UICollectionViewDiffableDataSource<ArtistPageSection, ArtistPageItem>!
    let backdropView = AmbientPaletteBackdropView()
    var barSolid: Bool?
    private var arrivalsWaiting = false
    let impactLight = UIImpactFeedbackGenerator(style: .light)
    let impactMedium = UIImpactFeedbackGenerator(style: .medium)
    var barFoot: BarFoot?
    lazy var lacking = DiscoverLacking(artist: artistName) { [weak self] in self?.profile?.mbid ?? self?.seedMBID }
    lazy var discover = DiscoverActions(host: self)

    var albums: [Album] { library.credited }
    var appearsOn: [Album] { library.appearsOn }
    var profile: ArtistProfile? { record?.profile }

    /// The page of the artist a credit names, under the name the library lists them by, with their records in it.
    ///
    /// `mbid` seeds the MusicBrainz lookup when the page is opened from a member or a band on another page, so a
    /// name shared by two artists still finds the right one. A name that comes with it is MusicBrainz's own and stays.
    init(artist credit: String, mbid: String? = nil) {
        artistName = mbid == nil ? Library.shared.artistName(for: credit) : credit
        seedMBID = mbid
        library = ArtistPageLibrary(artist: artistName, among: Library.shared.albums)
        super.init(nibName: nil, bundle: nil)
        record = ArtistProfileService.shared.stored(artist: artistName, mbid: mbid)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        loading?.cancel()
        photoTask?.cancel()
        patience?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .black
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.setFittingTitle(artistName, visibility: 0)
        setBarSolid(false)
        setupBackdrop()
        setupCollectionView()
        configureDataSource()
        applySnapshot()
        fetchPhoto()
        load()
        lacking.onChange = { [weak self] in self?.showArrivalsOnce() }
        lacking.open()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (page: ArtistDetailViewController, _) in
            page.reconfigure(where: { $0 == .lacking })
        }
        NotificationCenter.default.addObserver(self, selector: #selector(artworkChanged(_:)), name: AlbumArtworkCache.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(trackInfoChanged(_:)), name: TrackInfoService.didChange, object: nil)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        setNavigationBarDark(true)
        applyBarFoot()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setNavigationBarDark(false)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if navigationController?.topViewController === self || navigationController == nil { PreviewPlayer.shared.stop() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        backdropView.frame = view.bounds
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        collectionView?.contentInset.bottom = view.safeAreaInsets.bottom + 24
        collectionView?.verticalScrollIndicatorInsets.top = view.safeAreaInsets.top
        collectionView?.verticalScrollIndicatorInsets.bottom = view.safeAreaInsets.bottom
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { _ in self.collectionView.collectionViewLayout.invalidateLayout() })
    }

    func setupBackdrop() {
        backdropView.frame = view.bounds
        view.addSubview(backdropView)
        let album = signatureAlbum
        let cover = album.flatMap { $0.artwork ?? AlbumArtworkCache.shared.thumbnail(forAlbum: $0.title, artist: $0.artist) }
        applyPalette(from: cover, key: Self.paletteKey(album), animated: false)
    }

    /// The colours of a record's sleeve are filed under the record, so they go when its cover is changed.
    private static func paletteKey(_ album: Album?) -> String {
        album.map { "\($0.title)\0\($0.artist)" } ?? ""
    }

    /// The record that stands for the artist when there is no photo: the favourite, else the newest, else any.
    var signatureAlbum: Album? {
        library.favourite ?? library.latest ?? albums.first ?? appearsOn.first
    }

    func applyPalette(from image: UIImage?, key: String, animated: Bool) {
        ArtworkPaletteExtractor.palette(for: image, cacheKey: key, fallbackSeed: artistName) { [weak self] palette in
            guard let self else { return }
            self.backdropView.apply(palette, animated: animated)
            self.accent = AlbumDetailViewController.readableAccent(from: palette)
            self.reconfigure(where: { $0.followsAccent })
        }
    }

    /// The artist's photo through the caching service, swapped into the hero, with the page's colours taken from it.
    func fetchPhoto() {
        photoTask = Task { [weak self] in
            guard let name = self?.artistName else { return }
            let image = await ArtistImageService.shared.image(for: name)
            guard !Task.isCancelled, let self, let image else { return }
            self.photo = image
            self.applyPalette(from: image, key: "artistphoto\0\(name.lowercased())", animated: true)
            self.reconfigure(where: { $0 == .hero })
        }
    }

    /// Every lookup at once; each answer folds into its section as it lands. Last.fm's popular songs get
    /// `popularPatience` to answer before the list settles on what is known, so it never reorders under a finger.
    func load() {
        let records = albums.sorted { $0.tracks.count > $1.tracks.count }.map(\.title)
        let stream = ArtistPageLoader.arrivals(artist: artistName, mbid: seedMBID ?? record?.profile?.mbid, records: records)
        loading = Task { [weak self] in
            for await arrival in stream {
                guard let self, !Task.isCancelled else { return }
                self.receive(arrival)
            }
        }
        patience = Task { [weak self] in
            try? await Task.sleep(for: ArtistSongsState.patience)
            guard !Task.isCancelled, let self, !self.songs.answered else { return }
            self.songs.stopWaiting()
            self.applySnapshot(animated: true)
        }
    }

    func receive(_ arrival: ArtistPageArrival) {
        switch arrival {
        case .listening(let history):
            listening = history
            songs.receive(mine: library.yourTop(history))
        case .popular(let names):
            patience?.cancel()
            songs.receive(popular: library.popular(names))
        case .tags(let names):
            tags = names
        case .similar(let names):
            similar = names
        case .lastFM(let bio, let listeners, let plays):
            lastFMBio = bio
            reach = listeners.map { ($0, plays ?? 0) }
        case .profile(let answer):
            record = answer
            loadPortraits()
            lacking.open()
        }
        showArrivalsOnce()
    }

    /// Redraws the page for the answers that have come in: once for all that land together, and after the page has
    /// finished arriving, since laying its sections out again mid-push dropped six frames of it on an iPhone XS.
    private func showArrivalsOnce() {
        guard !arrivalsWaiting else { return }
        arrivalsWaiting = true
        let waits = transitionCoordinator?.animate(alongsideTransition: nil) { [weak self] _ in self?.showArrivals() } ?? false
        guard !waits else { return }
        DispatchQueue.main.async { [weak self] in self?.showArrivals() }
    }

    private func showArrivals() {
        guard arrivalsWaiting else { return }
        arrivalsWaiting = false
        applySnapshot(animated: true)
    }

    /// The photos of the members or bands the profile names, asked for once the profile is known.
    func loadPortraits() {
        let mbids = rails.flatMap(\.members).map(\.mbid)
        guard !portraitsAsked, !mbids.isEmpty else { return }
        portraitsAsked = true
        Task { [weak self] in
            let found = await ArtistPortraitService.shared.portraits(for: mbids)
            guard let self else { return }
            self.portraits = found
            self.reconfigure(where: { if case .member = $0 { true } else { false } })
            self.reconfigure(where: { $0 == .footer })
        }
    }

    /// The songs the list shows now, at most `ArtistSongsState.expandedCount`, with each one's plays.
    var currentSongs: [(track: Track, plays: Int)] {
        songs.songs(owned: library.owned, listening: listening)
    }

    /// Re-reads the artist's albums from the library after Get Info changed a song on this page or credited one to
    /// this artist.
    @objc func trackInfoChanged(_ notification: Notification) {
        guard let urls = notification.userInfo?[TrackInfoService.urlsKey] as? Set<URL> else { return }
        let shown = Set((albums + appearsOn).flatMap(\.tracks).map(\.fileURL))
        let key = ArtistNames.key(artistName)
        let named = Library.shared.allTracks.contains {
            urls.contains($0.fileURL) && (ArtistNames.key($0.artist) == key || ArtistNames.key($0.credit) == key)
        }
        guard named || !shown.isDisjoint(with: urls) else { return }
        library = ArtistPageLibrary(artist: artistName, among: Library.shared.albums)
        if let listening { songs.receive(mine: library.yourTop(listening)) }
        applySnapshot(animated: false)
        reconfigure(where: { _ in true })
    }

    /// Puts a cover that was found or changed in the hero, and the page in its colours, when it is the one standing in for a
    /// photo. Every other cover on the page follows its own album.
    @objc private func artworkChanged(_ notification: Notification) {
        guard photo == nil, let album = signatureAlbum, CoverChange(notification).concerns(album.title) else { return }
        AlbumArtworkCache.shared.loadArtwork(forAlbum: album.title, artist: album.artist) { [weak self] image in
            guard let self, photo == nil else { return }
            applyPalette(from: image, key: Self.paletteKey(album), animated: true)
        }
    }

    func ownedTracks() -> [Track] { library.owned }

    func playAll(shuffled: Bool) {
        var tracks = library.owned
        guard !tracks.isEmpty else { return }
        if shuffled { tracks.shuffle() }
        impactMedium.impactOccurred()
        AudioPlayer.shared.play(tracks, startingAt: 0)
    }

    func startStation() {
        impactMedium.impactOccurred()
        AudioPlayer.shared.startStation(seedArtist: artistName)
    }

    #if DEBUG
    /// Puts the shelf of what the library lacks into the middle of the screen for a capture, once the page has settled.
    func demoShowLacking() async {
        loadViewIfNeeded()
        for _ in 0..<60 where dataSource.indexPath(for: .lacking) == nil || record == nil { try? await Task.sleep(for: .milliseconds(200)) }
        try? await Task.sleep(for: .seconds(1))
        guard let place = dataSource.indexPath(for: .lacking) else { return }
        view.layoutIfNeeded()
        collectionView.scrollToItem(at: place, at: .centeredVertically, animated: false)
    }
    #endif
}
