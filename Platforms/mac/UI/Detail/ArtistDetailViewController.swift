import AppKit
import MidgarCore
import FlaccyCore

/// Immersive artist page: circular photo header over a palette backdrop,
/// genre chips, library stats, Play All / Shuffle All / Start Station glass
/// capsules, Last.fm popular tracks matched against the library, an albums
/// shelf and a similar-artists row, following the system appearance.
final class ArtistDetailViewController: NSViewController {

    var onOpenAlbum: ((Album) -> Void)?
    var onSelectArtist: ((String) -> Void)?

    private let artistName: String
    private let backdrop = AmbientBackdropView()
    private let scrollView = NSScrollView()
    private let photoTile = ArtworkTileView()
    private let nameLabel = NSTextField(wrappingLabelWithString: "")
    private let statsLabel = NSTextField(labelWithString: "")
    private let chipsRow = NSStackView()
    private let popularSection = NSStackView()
    private let popularTitle = NSTextField(labelWithString: String(localized: "Popular"))
    private let albumsShelf = AlbumShelfView()
    private let appearsOnShelf = AlbumShelfView()
    private let similarRow = SimilarArtistsRowView()
    private var albums: [Album] = []
    /// Albums the artist plays on without being their credit, so a composer on
    /// a Various Artists soundtrack has a page with their work on it.
    private var appearsOn: [Album] = []
    private var popularRows: [(row: DetailTrackRowView, track: Track)] = []
    private var popularPlayingURL: URL?
    private var usesAlbumCoverAsPhoto = false
    private var artworkObserver: ArtworkChangeObserver?

    init(artist: String) {
        self.artistName = artist
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = NSView()
        view.wantsLayer = true

        backdrop.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(backdrop)

        let document = DetailDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false

        photoTile.followsCoverShape = false
        photoTile.cornerRadius = 80
        photoTile.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.stringValue = artistName
        nameLabel.font = .systemFont(ofSize: 30, weight: .bold)
        nameLabel.textColor = MacColors.primaryLabel
        nameLabel.maximumNumberOfLines = 2

        statsLabel.font = .systemFont(ofSize: 12.5)
        statsLabel.textColor = MacColors.secondaryLabel

        chipsRow.orientation = .horizontal
        chipsRow.spacing = 8

        let playButton = GlassCapsuleButton(title: String(localized: "Play All"), symbolName: "play.fill", prominent: true)
        playButton.onClick = { [weak self] in self?.playAll(shuffled: false) }
        let shuffleButton = GlassCapsuleButton(title: String(localized: "Shuffle All"), symbolName: "shuffle")
        shuffleButton.onClick = { [weak self] in self?.playAll(shuffled: true) }
        let stationButton = GlassCapsuleButton(title: String(localized: "Start Station"), symbolName: "dot.radiowaves.left.and.right")
        stationButton.onClick = { [weak self] in self?.startStation() }
        let actions = MacLiquidGlass.buttonGroup([playButton, shuffleButton, stationButton], spacing: 10)

        let headerText = NSStackView(views: [nameLabel, statsLabel, chipsRow, actions])
        headerText.orientation = .vertical
        headerText.alignment = .leading
        headerText.spacing = 10
        headerText.setCustomSpacing(4, after: nameLabel)
        headerText.translatesAutoresizingMaskIntoConstraints = false

        popularTitle.font = .systemFont(ofSize: 15, weight: .bold)
        popularTitle.textColor = MacColors.primaryLabel
        popularSection.orientation = .vertical
        popularSection.alignment = .leading
        popularSection.spacing = 0
        popularSection.translatesAutoresizingMaskIntoConstraints = false
        popularSection.isHidden = true

        albumsShelf.translatesAutoresizingMaskIntoConstraints = false
        albumsShelf.onOpenAlbum = { [weak self] album in self?.onOpenAlbum?(album) }

        appearsOnShelf.translatesAutoresizingMaskIntoConstraints = false
        appearsOnShelf.onOpenAlbum = { [weak self] album in self?.onOpenAlbum?(album) }

        similarRow.translatesAutoresizingMaskIntoConstraints = false
        similarRow.onSelectArtist = { [weak self] name in self?.onSelectArtist?(name) }

        document.addSubview(photoTile)
        document.addSubview(headerText)
        document.addSubview(popularSection)
        document.addSubview(albumsShelf)
        document.addSubview(appearsOnShelf)
        document.addSubview(similarRow)

        scrollView.documentView = document
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.automaticallyAdjustsContentInsets = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            document.widthAnchor.constraint(equalTo: scrollView.widthAnchor),

            photoTile.topAnchor.constraint(equalTo: document.topAnchor, constant: 56),
            photoTile.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 32),
            photoTile.widthAnchor.constraint(equalToConstant: 160),
            photoTile.heightAnchor.constraint(equalToConstant: 160),

            headerText.leadingAnchor.constraint(equalTo: photoTile.trailingAnchor, constant: 28),
            headerText.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor, constant: -32),
            headerText.centerYAnchor.constraint(equalTo: photoTile.centerYAnchor),

            popularSection.topAnchor.constraint(equalTo: photoTile.bottomAnchor, constant: 32),
            popularSection.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 24),
            popularSection.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -24),

            albumsShelf.topAnchor.constraint(equalTo: popularSection.bottomAnchor, constant: 32),
            albumsShelf.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 34),
            albumsShelf.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -24),

            appearsOnShelf.topAnchor.constraint(equalTo: albumsShelf.bottomAnchor, constant: 32),
            appearsOnShelf.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 34),
            appearsOnShelf.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -24),

            similarRow.topAnchor.constraint(equalTo: appearsOnShelf.bottomAnchor, constant: 32),
            similarRow.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 34),
            similarRow.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor, constant: -32),
            similarRow.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -32),
        ])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(
            self, selector: #selector(refresh), name: Library.didUpdateNotification, object: nil
        )
        refresh()
        loadPhotoAndPalette()
        artworkObserver = ArtworkChangeObserver { [weak self] in self?.reloadAlbumCoverPhoto() }
        loadEnrichment()
        similarRow.load(artist: artistName)
        MidgarLog.info("Artist detail opened: \(artistName)", category: .ui)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        NotificationCenter.default.removeObserver(self, name: AudioPlayer.trackDidChange, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(playbackChanged), name: AudioPlayer.trackDidChange, object: nil
        )
        updatePlayingState()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        NotificationCenter.default.removeObserver(self, name: AudioPlayer.trackDidChange, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func playbackChanged() {
        guard view.window != nil else { return }
        updatePlayingState()
    }

    private func updatePlayingState() {
        let newURL = AudioPlayer.shared.currentTrack?.fileURL
        guard newURL != popularPlayingURL else { return }
        popularPlayingURL = newURL
        for (row, track) in popularRows {
            row.setPlaying(track.fileURL == newURL)
        }
    }

    @objc private func refresh() {
        let key = LibraryHygiene.artistKey(artistName)
        albums = []
        appearsOn = []
        for album in Library.shared.albums {
            if LibraryHygiene.artistKey(album.artist) == key {
                albums.append(album)
            } else if album.tracks.contains(where: { LibraryHygiene.artistKey($0.artist) == key }) {
                appearsOn.append(album)
            }
        }
        let trackCount = ownedTracks().count
        statsLabel.stringValue =
            String(localized: "\(albums.count + appearsOn.count) albums · \(trackCount) songs in your library")
        albumsShelf.configure(title: String(localized: "Albums"), albums: albums)
        appearsOnShelf.configure(title: String(localized: "Appears On"), albums: appearsOn)
        rebuildPopular()
    }

    /// Every library track this artist is on: the albums credited to them in
    /// full, plus the individual tracks they perform on somebody else's record.
    ///
    /// Taking only credited albums would hand a composer on a compilation an
    /// empty queue while the library holds thirty-one of their tracks. Mirrors
    /// `Core::artist_tracks` in the Linux client.
    private func ownedTracks() -> [Track] {
        let key = LibraryHygiene.artistKey(artistName)
        let ordered = { (tracks: [Track]) in
            TrackOrdering.ordered(
                tracks,
                number: { $0.trackNumber },
                path: { LibraryPathResolver.relativePath(for: $0.fileURL) },
                title: { $0.title },
                disc: { $0.discNumber }
            )
        }
        return albums.flatMap { ordered($0.tracks) }
            + appearsOn.flatMap { ordered($0.tracks.filter { LibraryHygiene.artistKey($0.artist) == key }) }
    }

    private var popularNames: [(name: String, playCount: Int, rank: Int)] = []

    private func rebuildPopular() {
        popularSection.arrangedSubviews.forEach { $0.removeFromSuperview() }
        popularRows = []
        let libraryTracks = ownedTracks()
        let preferred = SongVersions.shared.resolve(names: popularNames.map(\.name), owned: libraryTracks)
        var shown = Set<URL>()
        let matched: [(track: Track, rank: Int)] = popularNames.compactMap { popular in
            guard let track = preferred[popular.name] ?? libraryTracks.first(where: {
                $0.title.compare(popular.name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            }), shown.insert(track.fileURL).inserted else { return nil }
            return (track, popular.rank)
        }
        guard !matched.isEmpty else {
            popularSection.isHidden = true
            return
        }
        popularSection.isHidden = false
        popularSection.addArrangedSubview(popularTitle)
        popularSection.setCustomSpacing(8, after: popularTitle)
        let queue = matched.map(\.track)
        let currentPath = AudioPlayer.shared.currentTrack?.fileURL
        popularPlayingURL = currentPath
        for (index, entry) in matched.prefix(5).enumerated() {
            let row = DetailTrackRowView()
            row.configure(
                number: index + 1,
                title: entry.track.title,
                duration: entry.track.duration,
                loved: LovedTracksService.shared.isLoved(track: entry.track),
                isPlaying: currentPath == entry.track.fileURL,
                newMix: entry.track.showsNewMix,
                downloaded: entry.track.isDownloadedRemote,
                unavailable: entry.track.isUnavailableOffline
            )
            row.onDoubleClick = {
                MidgarLog.info("Playing popular track \(entry.track.title)", category: .playback)
                AudioPlayer.shared.play(queue, startingAt: index)
            }
            row.onToggleLove = { [weak self] in
                Task {
                    _ = await LovedTracksService.shared.toggleLove(track: entry.track)
                    self?.rebuildPopular()
                }
            }
            row.onMenu = { [weak row] in
                MacTrackMenuFactory.menu(for: entry.track, anchor: row)
            }
            popularSection.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: popularSection.widthAnchor).isActive = true
            popularRows.append((row, entry.track))
        }
    }

    private func loadPhotoAndPalette() {
        photoTile.showPlaceholder(seed: artistName, shimmering: true)
        applyPalette(from: nil, animated: false)
        Task { [weak self] in
            guard let self else { return }
            if let photo = await MacArtistImageService.shared.image(for: self.artistName) {
                self.photoTile.showImage(photo)
                self.applyPalette(from: photo, animated: true)
            } else if let first = self.albums.first {
                self.usesAlbumCoverAsPhoto = true
                AlbumArtworkCache.shared.loadThumbnail(
                    forAlbum: first.title, artist: first.artist
                ) { [weak self] image in
                    guard let self else { return }
                    if let image {
                        self.photoTile.showImage(image)
                        self.applyPalette(from: image, animated: true)
                    } else {
                        self.photoTile.stopShimmer()
                    }
                }
            } else {
                self.photoTile.stopShimmer()
            }
        }
    }

    /// An artist with no photo wears their first album's cover, so a changed
    /// cover has to reach this header too.
    private func reloadAlbumCoverPhoto() {
        guard usesAlbumCoverAsPhoto, let first = albums.first else { return }
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: first.title, artist: first.artist) { [weak self] image in
            guard let self, let image else { return }
            self.photoTile.showImage(image)
            self.applyPalette(from: image, animated: true)
        }
    }

    private func applyPalette(from image: NSImage?, animated: Bool) {
        ArtworkPaletteExtractor.palette(
            for: image,
            cacheKey: "artist\u{0}\(artistName)",
            fallbackSeed: artistName
        ) { [weak self] palette in
            self?.backdrop.apply(palette, animated: animated)
        }
    }

    private func loadEnrichment() {
        let artist = artistName
        Task { [weak self] in
            let tags = await DetailEnrichmentCache.shared.topTags(artist: artist)
            guard let self else { return }
            self.chipsRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for tag in tags.prefix(4) {
                self.chipsRow.addArrangedSubview(MacDetailChip.pill(text: tag, systemImage: nil))
            }
            self.chipsRow.isHidden = tags.isEmpty
        }
        Task { [weak self] in
            let popular = await DetailEnrichmentCache.shared.topTracks(artist: artist, limit: 12)
            guard let self else { return }
            self.popularNames = popular
            self.rebuildPopular()
        }
    }

    private func playAll(shuffled: Bool) {
        let tracks = ownedTracks()
        guard !tracks.isEmpty else { return }
        MidgarLog.info("Playing all by \(artistName) (shuffled: \(shuffled))", category: .playback)
        AudioPlayer.shared.play(shuffled ? tracks.shuffled() : tracks, startingAt: 0)
    }

    private func startStation() {
        AudioPlayer.shared.startStation(seedArtist: artistName)
        MacToast.show(String(localized: "Station started from \(artistName)"), style: .success, in: view.window)
    }
}

/// Horizontal shelf of album cards used inside the artist detail; opens the
/// album detail on click and offers the canonical album context menu.
final class AlbumShelfView: NSView {

    var onOpenAlbum: ((Album) -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let stack = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        titleLabel.font = .systemFont(ofSize: 15, weight: .bold)
        titleLabel.textColor = MacColors.primaryLabel
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        stack.orientation = .horizontal
        stack.spacing = 18
        stack.alignment = .top
        stack.translatesAutoresizingMaskIntoConstraints = false

        let document = DetailDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)

        scrollView.documentView = document
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.verticalScrollElasticity = .none
        scrollView.drawsBackground = false
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),

            scrollView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.heightAnchor.constraint(equalToConstant: 196),

            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            document.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
            document.heightAnchor.constraint(equalTo: scrollView.heightAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(title: String, albums: [Album]) {
        titleLabel.stringValue = title
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        isHidden = albums.isEmpty
        for album in albums {
            let card = AlbumShelfCard(album: album)
            card.onOpen = { [weak self] in self?.onOpenAlbum?(album) }
            stack.addArrangedSubview(card)
        }
    }
}

/// An album card on a detail page: its cover, its title and a second line,
/// the year on an artist's page or the artist where albums of many meet.
final class AlbumShelfCard: NSView {

    var onOpen: (() -> Void)?

    private let album: Album
    private let tile = ArtworkTileView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let yearLabel = NSTextField(labelWithString: "")
    private var artworkObserver: ArtworkChangeObserver?

    init(album: Album, subtitle: String? = nil) {
        self.album = album
        super.init(frame: .zero)
        artworkObserver = ArtworkChangeObserver { [weak self] in self?.reloadCover() }

        tile.cornerRadius = 10
        tile.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = album.title
        titleLabel.toolTip = album.title
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = MacColors.primaryLabel
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1

        let secondLine = subtitle ?? album.year
        yearLabel.stringValue = secondLine ?? ""
        yearLabel.toolTip = secondLine
        yearLabel.font = .systemFont(ofSize: 11)
        yearLabel.textColor = MacColors.secondaryLabel
        yearLabel.lineBreakMode = .byTruncatingTail
        yearLabel.maximumNumberOfLines = 1
        yearLabel.isHidden = secondLine == nil

        let labels = NSStackView(views: [titleLabel, yearLabel])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 1
        labels.translatesAutoresizingMaskIntoConstraints = false

        addSubview(tile)
        addSubview(labels)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 140),
            tile.topAnchor.constraint(equalTo: topAnchor),
            tile.leadingAnchor.constraint(equalTo: leadingAnchor),
            tile.trailingAnchor.constraint(equalTo: trailingAnchor),
            tile.heightAnchor.constraint(equalTo: tile.widthAnchor),
            labels.topAnchor.constraint(equalTo: tile.bottomAnchor, constant: 6),
            labels.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            labels.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            labels.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
        ])

        tile.showPlaceholder(seed: album.id, shimmering: true)
        let expected = album.id
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: album.title, artist: album.artist) { [weak self] image in
            guard let self, self.album.id == expected else { return }
            if let image {
                self.tile.showImage(image)
            } else {
                self.tile.stopShimmer()
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func reloadCover() {
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: album.title, artist: album.artist) { [weak self] image in
            guard let self else { return }
            if let image {
                self.tile.showImage(image)
            } else {
                self.tile.showPlaceholder(seed: self.album.id, shimmering: false)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        onOpen?()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        MacTrackMenuFactory.menu(for: album, anchor: self)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}
