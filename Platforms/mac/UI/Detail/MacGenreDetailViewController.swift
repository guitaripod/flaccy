import AppKit
import FlaccyCore
import MidgarCore

/// A genre's page on the Mac: a mosaic hero with the genre's name and size,
/// Play and Shuffle, its albums as a grid and its songs in the layout the
/// listener chose. It follows the library, so an album retagged into or out of
/// the genre lands as it happens, and the page closes once no album carries it.
final class MacGenreDetailViewController: NSViewController {

    let genreKey: String
    var onOpenAlbum: ((Album) -> Void)?
    var onVanish: (() -> Void)?
    private(set) var name = ""
    private(set) var albums: [Album] = []
    private(set) var tracks: [Track] = []
    private let mosaic = MosaicArtworkView()
    private let nameLabel = NSTextField(wrappingLabelWithString: "")
    private let summaryLabel = NSTextField(labelWithString: "")
    private let albumsTitle = NSTextField(labelWithString: String(localized: "Albums"))
    private let albumGrid = GenreAlbumGridView()
    private let songsTitle = NSTextField(labelWithString: String(localized: "Songs"))
    private let model = TrackPageModel(kind: .playlist)
    private var pageFrame: TrackPageFrameView?
    private var songsSection: TrackPageSongs?

    init(genreKey: String) {
        self.genreKey = genreKey
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = NSView()
        mosaic.translatesAutoresizingMaskIntoConstraints = false
        mosaic.shapeAsCover(radius: 12)
        let coverHost = NSView()
        coverHost.addSubview(mosaic)
        NSLayoutConstraint.activate([
            mosaic.topAnchor.constraint(equalTo: coverHost.topAnchor),
            mosaic.leadingAnchor.constraint(equalTo: coverHost.leadingAnchor),
            mosaic.trailingAnchor.constraint(equalTo: coverHost.trailingAnchor),
            mosaic.bottomAnchor.constraint(equalTo: coverHost.bottomAnchor),
        ])

        let eyebrow = NSTextField(labelWithString: GenreCopy.genre.localizedUppercase)
        eyebrow.font = .systemFont(ofSize: 11, weight: .semibold)
        eyebrow.textColor = .controlAccentColor

        nameLabel.font = .systemFont(ofSize: 28, weight: .bold)
        nameLabel.textColor = MacColors.primaryLabel
        nameLabel.wrap(atMost: 2)
        nameLabel.setAccessibilityIdentifier("genre.name")
        summaryLabel.font = .systemFont(ofSize: 12)
        summaryLabel.textColor = .secondaryLabelColor
        summaryLabel.setAccessibilityIdentifier("genre.size")

        let play = GlassCapsuleButton(title: String(localized: "Play"), symbolName: "play.fill", prominent: true)
        play.onClick = { [weak self] in self?.play(shuffled: false) }
        let shuffle = GlassCapsuleButton(title: String(localized: "Shuffle"), symbolName: "shuffle")
        shuffle.onClick = { [weak self] in self?.play(shuffled: true) }
        let actions = MacLiquidGlass.buttonGroup([play, shuffle], spacing: 10)

        let meta = NSStackView(views: [eyebrow, nameLabel, summaryLabel, actions])
        meta.orientation = .vertical
        meta.alignment = .leading
        meta.spacing = 8
        meta.setCustomSpacing(4, after: eyebrow)
        meta.setCustomSpacing(14, after: summaryLabel)

        for title in [albumsTitle, songsTitle] {
            title.font = .systemFont(ofSize: 15, weight: .bold)
            title.textColor = MacColors.primaryLabel
        }
        albumGrid.onOpenAlbum = { [weak self] album in self?.onOpenAlbum?(album) }

        model.pageName = { [weak self] in self?.name ?? "" }
        model.filterPlaceholder = String(localized: "Filter this genre")
        model.play = { tracks, index in AudioPlayer.shared.play(tracks, startingAt: index) }
        model.menu = { entry, anchor in MacTrackMenuFactory.menu(for: entry.track, anchor: anchor) }

        let hero = TrackHeroView(cover: coverHost, text: meta)
        let pageFrame = TrackPageFrameView(hero: hero)
        pageFrame.translatesAutoresizingMaskIntoConstraints = false
        let songsSection = TrackPageSongs(model: model, frame: pageFrame) { model in
            TrackBlocksSurface(model: model, columns: false)
        }
        pageFrame.setBody([albumsTitle, albumGrid, songsTitle, songsSection.view])
        view.addSubview(pageFrame)
        self.pageFrame = pageFrame
        self.songsSection = songsSection
        NSLayoutConstraint.activate([
            pageFrame.topAnchor.constraint(equalTo: view.topAnchor),
            pageFrame.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pageFrame.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            pageFrame.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(libraryChanged), name: Library.didUpdateNotification, object: nil)
        center.addObserver(self, selector: #selector(libraryChanged), name: SongVersions.didChange, object: nil)
        center.addObserver(self, selector: #selector(playbackChanged), name: AudioPlayer.trackDidChange, object: nil)
        center.addObserver(self, selector: #selector(playbackChanged), name: AudioPlayer.playbackStateDidChange, object: nil)
        center.addObserver(self, selector: #selector(lovedChanged), name: LovedTracksService.didChange, object: nil)
        render()
        MidgarLog.info("Genre page opened: \(name), \(albums.count) albums, \(tracks.count) songs", category: .ui)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func libraryChanged() {
        render()
    }

    @objc private func playbackChanged() {
        guard view.window != nil else { return }
        songsSection?.refreshPlaying()
    }

    @objc private func lovedChanged() {
        guard view.window != nil else { return }
        songsSection?.refreshLoved()
    }

    private func render() {
        guard let genre = LibraryGenres.genre(key: genreKey, in: Library.shared.albums) else {
            albums = []
            tracks = []
            onVanish?()
            return
        }
        name = genre.item.name
        albums = genre.albums
        tracks = LibraryGenres.tracks(of: albums)
        nameLabel.stringValue = name
        summaryLabel.stringValue = GenreCopy.size(albums: albums.count, songs: tracks.count)
        mosaic.configure(albums: genre.item.covers.map { (title: $0.title, artist: $0.artist) }, fallbackSeed: name)
        albumGrid.configure(albums: albums)
        let entries = tracks.enumerated().map { index, track in TrackPageEntry(track: track, number: index + 1, rowID: nil) }
        pageFrame?.preservingScroll {
            songsSection?.update(entries: entries, sections: nil)
        }
    }

    func play(shuffled: Bool) {
        guard !tracks.isEmpty else { return }
        MidgarLog.info("Playing genre \(name) (shuffled: \(shuffled))", category: .playback)
        AudioPlayer.shared.play(shuffled ? tracks.shuffled() : tracks, startingAt: 0)
    }
}

/// The albums of a genre as a grid that wraps to the page's width, each card
/// opening its album and offering the album menu.
final class GenreAlbumGridView: NSView {

    var onOpenAlbum: ((Album) -> Void)?

    private static let cardSize = NSSize(width: 140, height: 200)
    private static let spacing = NSSize(width: 18, height: 22)
    private var cards: [AlbumShelfCard] = []
    private var renderedIDs: [String] = []
    private lazy var height = heightAnchor.constraint(equalToConstant: 0)

    override var isFlipped: Bool { true }

    func configure(albums: [Album]) {
        height.isActive = true
        let ids = albums.map(\.id)
        guard ids != renderedIDs else { return }
        renderedIDs = ids
        cards.forEach { $0.removeFromSuperview() }
        cards = albums.map { album in
            let card = AlbumShelfCard(album: album, subtitle: album.artist)
            card.onOpen = { [weak self] in self?.onOpenAlbum?(album) }
            card.translatesAutoresizingMaskIntoConstraints = true
            addSubview(card)
            return card
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let size = Self.cardSize
        let fromTheRight = userInterfaceLayoutDirection == .rightToLeft
        let columns = max(1, Int((bounds.width + Self.spacing.width) / (size.width + Self.spacing.width)))
        for (index, card) in cards.enumerated() {
            let start = CGFloat(index % columns) * (size.width + Self.spacing.width)
            let row = CGFloat(index / columns)
            card.frame = NSRect(
                x: fromTheRight ? bounds.width - start - size.width : start,
                y: row * (size.height + Self.spacing.height),
                width: size.width,
                height: size.height
            )
        }
        let rows = (cards.count + columns - 1) / columns
        let wanted = rows == 0 ? 0 : CGFloat(rows) * size.height + CGFloat(rows - 1) * Self.spacing.height
        if height.constant != wanted { height.constant = wanted }
    }
}
