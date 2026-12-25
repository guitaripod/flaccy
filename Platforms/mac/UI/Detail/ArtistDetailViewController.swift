import AppKit
import Combine
import FlaccyCore
import MidgarCore

/// The artist page on the Mac, the same page as the iPhone's: the photo full-bleed under the name, Top Songs
/// beside the newest record and the favourite, the person's own history year by year, the discography by kind,
/// what the artist appears on, the members with their instruments and years, artists fans also like, and their
/// story with the facts and links around it. Below the hero it follows the system appearance.
final class ArtistDetailViewController: NSViewController {

    var onOpenAlbum: ((Album) -> Void)?
    var onSelectArtist: ((String) -> Void)?
    /// Opens another artist with the MusicBrainz id that names them, so a member shares no page with a namesake.
    var onSelectArtistWithID: ((String, String?) -> Void)?
    /// Discover's pages on the stack this one stands on, for the records the library does not have.
    var discoverPages: MacDiscoverPages?

    /// How wide a record's cover is.
    static let recordWidth: CGFloat = 150

    /// Where the feature cards stand: in a column beside Top Songs, in a row under it, or one under the other where a row
    /// would leave each card too little for its words.
    private enum FeaturePlacement {
        case beside, across, stacked
    }

    let artistName: String
    private let seedMBID: String?
    private var library: ArtistPageLibrary
    private var listening: ArtistListening?
    private var songs = ArtistSongsState()
    private var tags: [String] = []
    private var similar: [String] = []
    private var lastFMBio: String?
    private var reach: (listeners: Int, plays: Int)?
    private var record: ArtistProfileRecord?
    private var portraits: [String: URL] = [:]
    private var portraitsAsked = false
    private var shelf: ReleaseShelf = .all
    private var storyExpanded = false
    private var photo: NSImage?
    private var sleeve: NSImage?
    private var accent: NSColor = .flaccyAccent
    private var loading: Task<Void, Never>?
    private var patience: Task<Void, Never>?
    private var artworkObserver: ArtworkChangeObserver?
    private var songRows: [(row: DetailTrackRowView, track: Track)] = []
    private var downloads: AnyCancellable?
    private var playingURL: URL?

    private let backdrop = AmbientBackdropView()
    private let scrollView = NSScrollView()
    private let document = MacPageDocumentView()
    private let hero = MacArtistHeroView()
    private let actions = NSStackView()
    private let moreButton = GlassCapsuleButton(title: String(localized: "More"), symbolName: "ellipsis", iconOnly: true)
    private let playButton = GlassCapsuleButton(title: String(localized: "Play"), symbolName: "play.fill", prominent: true)
    private let shuffleButton = GlassCapsuleButton(title: String(localized: "Shuffle"), symbolName: "shuffle")
    private let band = NSStackView()
    private let songsColumn = NSStackView()
    private let songsHeading = MacArtistHeading()
    private let songsList = NSStackView()
    private let featuresColumn = NSStackView()
    private var featureWidths: [NSLayoutConstraint] = []
    private var featurePlacement = FeaturePlacement.beside
    private lazy var featuresBeside = featuresColumn.widthAnchor.constraint(equalToConstant: 380)
    private lazy var featuresAcross = featuresColumn.widthAnchor.constraint(equalTo: band.widthAnchor)
    private let listeningSlot = NSStackView()
    private let discographyHeading = MacArtistHeading()
    private let discographyGrid = MacFlowGridView()
    private let appearsHeading = MacArtistHeading()
    private let appearsGrid = MacFlowGridView()
    private lazy var lacking = MacArtistLackingView(artist: artistName, mbid: { [weak self] in self?.profile?.mbid ?? self?.seedMBID }, host: self, pages: discoverPages)
    private let railsSlot = NSStackView()
    private let similarHeading = MacArtistHeading()
    private let similarGrid = MacFlowGridView()
    private let aboutHeading = MacArtistHeading()
    private let story = MacArtistStoryView()
    private let factsGrid = MacFlowGridView()
    private let linksRow = MacWrapView()
    private let footer = MacDiscoverSourcesView.make()
    private let body = NSStackView()
    private var bodyWidth: NSLayoutConstraint!

    /// The page of the artist `credit` names, under the name the library lists them by. A MusicBrainz id comes with the
    /// name it belongs to, which is kept.
    init(artist credit: String, mbid: String? = nil) {
        artistName = mbid == nil ? Library.shared.artistName(for: credit) : credit
        seedMBID = mbid
        library = ArtistPageLibrary(artist: artistName, among: Library.shared.albums)
        record = ArtistProfileService.shared.stored(artist: artistName, mbid: mbid)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        loading?.cancel()
        patience?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(backdrop)

        document.translatesAutoresizingMaskIntoConstraints = false
        document.onWidthChange = { [weak self] _ in self?.fitBody() }
        hero.translatesAutoresizingMaskIntoConstraints = false
        hero.onPhotoClick = { [weak self] in self?.showPhoto() }
        document.addSubview(hero)

        buildActions()
        buildBody()
        body.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(body)

        scrollView.documentView = document
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        bodyWidth = body.widthAnchor.constraint(equalTo: document.widthAnchor, constant: -MacArtistPageMargin.inset(for: 0) * 2)
        bodyWidth.priority = NSLayoutConstraint.Priority(999)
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
            hero.topAnchor.constraint(equalTo: document.topAnchor),
            hero.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            hero.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            body.topAnchor.constraint(equalTo: hero.bottomAnchor, constant: 24),
            body.centerXAnchor.constraint(equalTo: document.centerXAnchor),
            bodyWidth,
            body.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -48),
        ])
    }

    private func buildActions() {
        playButton.onClick = { [weak self] in self?.playAll(shuffled: false) }
        shuffleButton.onClick = { [weak self] in self?.playAll(shuffled: true) }
        let station = GlassCapsuleButton(title: String(localized: "Start Station"), symbolName: "dot.radiowaves.left.and.right")
        station.onClick = { [weak self] in self?.startStation() }
        moreButton.onClick = { [weak self] in self?.showMoreMenu() }
        let group = MacLiquidGlass.buttonGroup([playButton, shuffleButton, station, moreButton], spacing: 10)
        actions.addArrangedSubview(group)
    }

    private func buildBody() {
        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = 40

        songsHeading.onChip = { [weak self] index in self?.choose(index == 1 ? .mine : .popular) }
        songsHeading.onTrailing = { [weak self] in
            self?.songs.expanded.toggle()
            self?.renderSongs()
        }
        songsList.orientation = .vertical
        songsList.alignment = .leading
        songsList.spacing = 0
        songsColumn.orientation = .vertical
        songsColumn.alignment = .leading
        songsColumn.spacing = 12
        songsColumn.addArrangedSubview(songsHeading)
        songsColumn.addArrangedSubview(songsList)
        songsHeading.widthAnchor.constraint(equalTo: songsColumn.widthAnchor).isActive = true
        songsList.widthAnchor.constraint(equalTo: songsColumn.widthAnchor).isActive = true
        featuresColumn.orientation = .vertical
        featuresColumn.alignment = .leading
        featuresColumn.spacing = 14
        featuresBeside.isActive = true
        band.orientation = .horizontal
        band.alignment = .top
        band.spacing = 40
        band.addArrangedSubview(songsColumn)
        band.addArrangedSubview(featuresColumn)

        listeningSlot.orientation = .vertical
        discographyHeading.onChip = { [weak self] index in
            guard let self else { return }
            self.shelf = self.library.shelves[index]
            self.renderDiscography()
        }
        discographyGrid.itemWidth = Self.recordWidth
        appearsGrid.itemWidth = Self.recordWidth
        railsSlot.orientation = .vertical
        railsSlot.alignment = .leading
        railsSlot.spacing = 32
        similarGrid.itemWidth = MacArtistPortraitView.width
        similarGrid.rowSpacing = 18
        story.onToggle = { [weak self] in
            guard let self else { return }
            self.storyExpanded.toggle()
            self.renderAbout()
        }
        story.onLink = { url in NSWorkspace.shared.open(url) }
        factsGrid.itemWidth = 240
        factsGrid.rowSpacing = 14

        let sections: [NSView] = [
            actions, band, listeningSlot,
            Self.section(discographyHeading, discographyGrid), Self.section(appearsHeading, appearsGrid),
            lacking, railsSlot, Self.section(similarHeading, similarGrid),
            Self.section(aboutHeading, story, factsGrid, linksRow), footer,
        ]
        for section in sections {
            body.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        }
        body.setCustomSpacing(28, after: actions)
    }

    private static func section(_ views: NSView...) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        for view in views { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return stack
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        keepSourcesAboveTransport()
    }

    /// The page runs under the window's floating transport bar, so its bottom safe area becomes the scroll view's inset and
    /// the line that credits the sources can always scroll clear of the bar.
    private func keepSourcesAboveTransport() {
        let bottom = view.safeAreaInsets.bottom
        guard scrollView.contentInsets.bottom != bottom else { return }
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: bottom, right: 0)
        scrollView.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: bottom, right: 0)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(self, selector: #selector(libraryChanged), name: Library.didUpdateNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        artworkObserver = ArtworkChangeObserver { [weak self] change in
            guard let self, (library.credited + library.appearsOn).contains(where: { change.concerns($0.title) }) else { return }
            loadSleeve()
            renderAll()
        }
        loadSleeve()
        loadPhoto()
        renderAll()
        load()
        lacking.open()
        MidgarLog.info("Artist detail opened: \(artistName)", category: .ui)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        NotificationCenter.default.removeObserver(self, name: AudioPlayer.trackDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(playbackChanged), name: AudioPlayer.trackDidChange, object: nil)
        updatePlaying()
        downloads = RemoteDownloadQueue.marksDidChange.sink { [weak self] in self?.refreshDownloads() }
        refreshDownloads()
    }

    private func refreshDownloads() {
        for (row, track) in songRows { row.setDownload(track.downloadMark) }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        downloads = nil
        NotificationCenter.default.removeObserver(self, name: AudioPlayer.trackDidChange, object: nil)
    }

    /// Gives the page the margins and the feature cards the place its width allows.
    private func fitBody() {
        let width = document.bounds.width
        guard width > 0 else { return }
        let inset = MacArtistPageMargin.inset(for: width)
        if bodyWidth.constant != -inset * 2 { bodyWidth.constant = -inset * 2 }
        let room = width - inset * 2
        let cards = featuresColumn.arrangedSubviews.count
        let placement: FeaturePlacement = room >= 980 && cards > 0 ? .beside : room >= 300 * CGFloat(cards) ? .across : .stacked
        if placement != featurePlacement { placeFeatures(placement) }
    }

    @objc private func scrolled() {
        hero.follow(offset: scrollView.contentView.bounds.origin.y)
    }

    @objc private func libraryChanged() {
        library = ArtistPageLibrary(artist: artistName, among: Library.shared.albums)
        if let listening { songs.receive(mine: library.yourTop(listening)) }
        renderAll()
    }

    @objc private func playbackChanged() {
        guard view.window != nil else { return }
        updatePlaying()
    }

    private func updatePlaying() {
        let current = AudioPlayer.shared.currentTrack?.fileURL
        guard current != playingURL else { return }
        playingURL = current
        for (row, track) in songRows { row.setPlaying(track.fileURL == current) }
    }

    private func load() {
        let records = library.credited.sorted { $0.tracks.count > $1.tracks.count }.map(\.title)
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
            self.renderSongs()
        }
    }

    private func receive(_ arrival: ArtistPageArrival) {
        switch arrival {
        case .listening(let history):
            listening = history
            songs.receive(mine: library.yourTop(history))
            renderSongs()
            renderListening()
            renderHero()
        case .popular(let names):
            patience?.cancel()
            songs.receive(popular: library.popular(names))
            renderSongs()
        case .tags(let names):
            tags = names
            renderAbout()
        case .similar(let names):
            similar = names
            renderSimilar()
        case .lastFM(let bio, let listeners, let plays):
            lastFMBio = bio
            reach = listeners.map { ($0, plays ?? 0) }
            renderAbout()
        case .profile(let answer):
            record = answer
            renderHero()
            renderRails()
            renderAbout()
            loadPortraits()
            lacking.open()
        }
    }

    private var profile: ArtistProfile? { record?.profile }

    private var rails: [(title: String, members: [ArtistMember])] { ArtistPageCopy.memberRails(profile) }

    private func loadPortraits() {
        let mbids = rails.flatMap(\.members).map(\.mbid)
        guard !portraitsAsked, !mbids.isEmpty else { return }
        portraitsAsked = true
        Task { [weak self] in
            let found = await ArtistPortraitService.shared.portraits(for: mbids)
            guard let self else { return }
            self.portraits = found
            self.renderRails()
            self.renderAbout()
        }
    }

    private var signatureAlbum: Album? {
        library.favourite ?? library.latest ?? library.credited.first ?? library.appearsOn.first
    }

    private func loadSleeve() {
        guard let album = signatureAlbum else { return }
        AlbumArtworkCache.shared.loadArtwork(forAlbum: album.title, artist: album.artist) { [weak self] image in
            guard let self, let image else { return }
            self.sleeve = image
            if self.photo == nil { self.applyPalette(from: image, key: "artist\u{0}\(self.artistName)") }
            self.renderHero()
        }
    }

    private func loadPhoto() {
        applyPalette(from: nil, key: "artist\u{0}\(artistName)")
        Task { [weak self] in
            guard let name = self?.artistName, let image = await ArtistImageService.shared.image(for: name), let self else { return }
            self.photo = image
            self.applyPalette(from: image, key: "artistphoto\u{0}\(name)")
            self.renderHero()
        }
    }

    private func applyPalette(from image: NSImage?, key: String) {
        ArtworkPaletteExtractor.palette(for: image, cacheKey: key, fallbackSeed: artistName) { [weak self] palette in
            guard let self else { return }
            self.backdrop.apply(palette, animated: true)
            self.accent = palette.dominant.readableOnDark
            self.renderHero()
            self.renderSongs()
            self.renderFeatures()
            self.renderListening()
            self.renderDiscography()
        }
    }

    private func renderAll() {
        renderHero()
        renderSongs()
        renderFeatures()
        renderListening()
        renderDiscography()
        renderAppearsOn()
        renderRails()
        renderSimilar()
        renderAbout()
    }

    private func renderHero() {
        hero.configure(MacArtistHeroContent(
            name: artistName,
            eyebrow: ArtistPageCopy.eyebrow(profile),
            lifeLine: ArtistPageCopy.lifeLine(profile),
            metaLine: ArtistPageCopy.metaLine(library),
            standing: ArtistPageCopy.standing(listening),
            photo: photo,
            sleeve: sleeve,
            accent: accent
        ))
        playButton.isEnabled = !library.owned.isEmpty
        shuffleButton.isEnabled = !library.owned.isEmpty
    }

    private func renderSongs() {
        songsList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        songRows = []
        let entries = songs.answered ? songs.songs(owned: library.owned, listening: listening) : []
        songsColumn.isHidden = entries.isEmpty
        songsHeading.configure(
            title: songs.title,
            chips: songs.showsChips ? [String(localized: "Popular"), String(localized: "Your Top")] : [],
            selected: songs.pick == .mine ? 1 : 0,
            accent: accent,
            trailing: songs.moreTitle(count: entries.count)
        )
        let queue = entries.map(\.track)
        let current = AudioPlayer.shared.currentTrack?.fileURL
        playingURL = current
        for (index, entry) in entries.prefix(songs.expanded ? ArtistSongsState.expandedCount : ArtistSongsState.shown).enumerated() {
            let row = DetailTrackRowView()
            let plays = entry.plays > 0 ? ArtistPageCopy.plays(entry.plays) : nil
            row.configure(
                number: index + 1,
                title: entry.track.title,
                duration: entry.track.duration,
                loved: LovedTracksService.shared.isLoved(track: entry.track),
                isPlaying: current == entry.track.fileURL,
                subtitle: [entry.track.albumTitle, plays].compactMap { $0 }.joinedByDots(),
                newMix: entry.track.showsNewMix,
                download: entry.track.downloadMark,
                unavailable: entry.track.isUnavailableOffline
            )
            row.onDoubleClick = { AudioPlayer.shared.play(queue, startingAt: index) }
            row.onToggleLove = { [weak self] in
                Task {
                    _ = await LovedTracksService.shared.toggleLove(track: entry.track)
                    self?.renderSongs()
                }
            }
            row.onMenu = { [weak row] in
                var options = MacTrackMenuFactory.TrackOptions()
                options.includeGoToArtist = false
                return MacTrackMenuFactory.menu(for: entry.track, anchor: row, options: options)
            }
            songsList.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: songsList.widthAnchor).isActive = true
            songRows.append((row, entry.track))
        }
    }

    private func renderFeatures() {
        featuresColumn.arrangedSubviews.forEach { $0.removeFromSuperview() }
        featureWidths.removeAll()
        if let album = library.latest {
            let detail = [ArtistPageCopy.releaseSubtitle(album, kind: library.kind(of: album)), ArtistPageCopy.songs(album.tracks.count)].joinedByDots()
            addFeature(album, eyebrow: String(localized: "Latest Release"), detail: detail)
        }
        if let album = library.favourite {
            let plays = ArtistPageCopy.plays(album.tracks.reduce(0) { $0 + max(0, $1.playCount) })
            let detail = [plays, ArtistDiscography.year(of: album.year)?.asYear()].compactMap(\.self).joinedByDots()
            addFeature(album, eyebrow: String(localized: "Your Most Played"), detail: detail)
        }
        featuresColumn.isHidden = featuresColumn.arrangedSubviews.isEmpty
        fitBody()
    }

    private func addFeature(_ album: Album, eyebrow: String, detail: String) {
        let card = MacArtistFeatureCard(album: album, eyebrow: eyebrow, detail: detail, accent: accent)
        card.onOpen = { [weak self] in self?.onOpenAlbum?(album) }
        featuresColumn.addArrangedSubview(card)
        let width = card.widthAnchor.constraint(equalTo: featuresColumn.widthAnchor)
        width.isActive = featurePlacement != .across
        featureWidths.append(width)
    }

    /// Beside Top Songs the feature cards stack in a 380-point column; under it they share the page's width in a row,
    /// so a narrow window doesn't leave half the band empty.
    private func placeFeatures(_ placement: FeaturePlacement) {
        featurePlacement = placement
        let beside = placement == .beside
        let inRow = placement == .across
        NSLayoutConstraint.deactivate([featuresBeside, featuresAcross] + featureWidths)
        band.orientation = beside ? .horizontal : .vertical
        band.alignment = beside ? .top : .leading
        featuresColumn.orientation = inRow ? .horizontal : .vertical
        featuresColumn.distribution = inRow ? .fillEqually : .fill
        featuresColumn.alignment = inRow ? .top : .leading
        NSLayoutConstraint.activate([beside ? featuresBeside : featuresAcross] + (inRow ? [] : featureWidths))
    }

    private func renderListening() {
        listeningSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard let listening, listening.plays > 0 else {
            listeningSlot.isHidden = true
            return
        }
        listeningSlot.isHidden = false
        let card = MacArtistListeningCard(
            artist: artistName,
            facts: listening.facts(owned: library.ownedLengths),
            listening: listening,
            unheard: library.unheard(listening).count,
            accent: accent
        )
        card.onPlayUnheard = { [weak self] in self?.playUnheard() }
        listeningSlot.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: listeningSlot.widthAnchor).isActive = true
    }

    private func renderDiscography() {
        let shelves = library.shelves
        if !shelves.contains(shelf) { shelf = .all }
        discographyHeading.configure(
            title: String(localized: "Discography"),
            chips: shelves.map(ArtistPageCopy.shelf),
            selected: shelves.firstIndex(of: shelf) ?? 0,
            accent: accent
        )
        let albums = library.credited.filter { shelf.holds(library.kind(of: $0)) }
        discographyGrid.set(albums.map { album in
            let card = AlbumShelfCard(album: album, subtitle: ArtistPageCopy.releaseSubtitle(album, kind: library.kind(of: album)), width: Self.recordWidth)
            card.onOpen = { [weak self] in self?.onOpenAlbum?(album) }
            return card
        })
        discographyGrid.superview?.isHidden = library.credited.isEmpty
    }

    private func renderAppearsOn() {
        appearsHeading.configure(title: String(localized: "Appears On"))
        appearsGrid.set(library.appearsOn.map { album in
            let card = AlbumShelfCard(album: album, subtitle: album.artist, width: Self.recordWidth)
            card.onOpen = { [weak self] in self?.onOpenAlbum?(album) }
            return card
        })
        appearsGrid.superview?.isHidden = library.appearsOn.isEmpty
    }

    private func renderRails() {
        railsSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for rail in rails {
            let heading = MacArtistHeading()
            heading.configure(title: rail.title)
            let grid = MacFlowGridView()
            grid.itemWidth = MacArtistPortraitView.width
            grid.rowSpacing = 18
            grid.set(rail.members.map { member in
                let portrait = MacArtistPortraitView(
                    name: member.name,
                    detail: ArtistPageCopy.roles(member),
                    years: ArtistPageCopy.years(member),
                    photo: portraits[member.mbid.lowercased()]
                )
                portrait.onOpen = { [weak self] in self?.openArtist(member.name, mbid: member.mbid) }
                return portrait
            })
            let section = Self.section(heading, grid)
            railsSlot.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: railsSlot.widthAnchor).isActive = true
        }
        railsSlot.isHidden = rails.isEmpty
    }

    private func renderSimilar() {
        similarHeading.configure(title: String(localized: "Fans Also Like"))
        similarGrid.set(similar.map { name in
            let key = ArtistNames.key(name)
            let count = Library.shared.albums.count { ArtistNames.key($0.artist) == key }
            let detail: String? = count == 0 ? nil : (count == 1 ? String(localized: "1 album") : String(localized: "\(count) albums"))
            let portrait = MacArtistPortraitView(name: name, detail: detail, years: nil, searchesByName: true)
            portrait.onOpen = { [weak self] in self?.openArtist(name, mbid: nil) }
            return portrait
        })
        similarGrid.superview?.isHidden = similar.isEmpty
    }

    private var storyText: String? { record?.story?.text ?? lastFMBio }

    /// The page the story opens: Grokipedia's, else the Wikipedia article, else the artist's Last.fm page.
    private var storyLinks: [ArtistStoryLink] {
        ArtistStoryLink.links(story: record?.story, lastFMBio: lastFMBio != nil, artist: artistName)
    }

    private func renderAbout() {
        aboutHeading.configure(title: String(localized: "About"))
        if let text = storyText {
            story.configure(text: text, expanded: storyExpanded, links: storyLinks)
        }
        story.isHidden = storyText == nil
        let genres = (profile?.genres).flatMap { $0.isEmpty ? nil : $0 } ?? Array(tags.prefix(ArtistProfile.genreLimit))
        let facts = ArtistPageCopy.facts(profile: profile, genres: genres, reach: reach)
        factsGrid.set(facts.map { MacArtistFactView($0) })
        factsGrid.isHidden = facts.isEmpty
        linksRow.set((profile?.links ?? []).compactMap { link in
            guard let url = URL(string: link.url) else { return nil }
            let chip = MacArtistLinkChip(kind: link.kind, url: url)
            chip.onClick = { NSWorkspace.shared.open(url) }
            return chip
        })
        linksRow.isHidden = linksRow.isEmpty
        aboutHeading.superview?.isHidden = story.isHidden && factsGrid.isHidden && linksRow.isHidden
        let sources = ArtistPageCopy.sources(
            profile: profile != nil,
            story: record?.story != nil,
            lastFM: reach != nil || (record?.story == nil && lastFMBio != nil),
            portraits: !portraits.isEmpty
        )
        if let sources {
            let article = record?.story.flatMap { URL(string: $0.url) }
            footer.show(DiscoverSources.artist(sources, article: article), colour: MacColors.secondaryLabel, link: MacColors.primaryLabel)
        }
        footer.isHidden = sources == nil
    }

    private func choose(_ pick: ArtistSongsState.Pick) {
        guard pick != songs.pick else { return }
        songs.choose(pick)
        renderSongs()
    }

    private func openArtist(_ name: String, mbid: String?) {
        if let onSelectArtistWithID {
            onSelectArtistWithID(name, mbid)
        } else {
            onSelectArtist?(name)
        }
    }

    private func playAll(shuffled: Bool) {
        let tracks = library.owned
        guard !tracks.isEmpty else { return }
        MidgarLog.info("Playing all by \(artistName) (shuffled: \(shuffled))", category: .playback)
        AudioPlayer.shared.play(shuffled ? tracks.shuffled() : tracks, startingAt: 0)
    }

    private func startStation() {
        AudioPlayer.shared.startStation(seedArtist: artistName)
        MacToast.show(String(localized: "Station started from \(artistName)"), style: .success, in: view.window)
    }

    private func playUnheard() {
        guard let listening else { return }
        let unheard = library.unheard(listening).shuffled()
        guard !unheard.isEmpty else { return }
        AudioPlayer.shared.play(unheard, startingAt: 0)
        MacToast.show(String(localized: "Playing \(unheard.count) unheard songs"), style: .success, in: view.window)
    }

    private func showPhoto() {
        guard let photo else { return }
        presentAsSheet(MacArtistPhotoViewController(image: photo, name: artistName))
    }

    /// Songs not heard yet, the artist's MusicBrainz entry, the story's source and the artist's own links.
    private func showMoreMenu() {
        let menu = NSMenu()
        if let listening {
            let count = library.unheard(listening).count
            if count > 0 { menu.addItem(item(String(localized: "Play \(count) Unheard Songs"), symbol: "sparkles") { [weak self] in self?.playUnheard() }) }
        }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        if let mbid = profile?.mbid, let url = ArtistPageCopy.musicBrainzURL(mbid) {
            menu.addItem(item(String(localized: "Open in MusicBrainz"), symbol: "info.circle") { NSWorkspace.shared.open(url) })
        }
        for source in storyLinks {
            let entry = item(String(localized: "Open in \(source.label)"), symbol: "book") { NSWorkspace.shared.open(source.url) }
            if let mark = source.mark.flatMap({ NSImage.brandMark($0, side: 15) }) { entry.image = mark }
            menu.addItem(entry)
        }
        for link in profile?.links ?? [] {
            guard let url = URL(string: link.url) else { continue }
            menu.addItem(item(ArtistPageCopy.link(link.kind), symbol: ArtistPageCopy.linkSymbol(link.kind)) { NSWorkspace.shared.open(url) })
        }
        guard menu.numberOfItems > 0 else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: moreButton.bounds.height + 4), in: moreButton)
    }

    #if DEBUG
    /// Scrolls down by most of a window for a capture; false once the foot of the page is showing.
    func debugScrollOnePage() -> Bool {
        let clip = scrollView.contentView
        let bottom = max(0, (scrollView.documentView?.frame.height ?? 0) + scrollView.contentInsets.bottom - clip.bounds.height)
        guard clip.bounds.origin.y < bottom - 1 else { return false }
        clip.scroll(to: NSPoint(x: 0, y: min(bottom, clip.bounds.origin.y + clip.bounds.height * 0.85)))
        scrollView.reflectScrolledClipView(clip)
        return true
    }

    /// Puts the shelf of what the library lacks into the middle of the window.
    func demoShowLacking() {
        view.layoutSubtreeIfNeeded()
        guard let document = scrollView.documentView, !lacking.isHidden else { return }
        let (clip, frame) = (scrollView.contentView, lacking.convert(lacking.bounds, to: document))
        clip.scroll(to: NSPoint(x: 0, y: min(max(frame.midY - clip.bounds.height / 2, 0), document.frame.height - clip.bounds.height)))
        scrollView.reflectScrolledClipView(clip)
    }

    func debugScrollToTop() {
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }
    #endif

    private func item(_ title: String, symbol: String, action: @escaping @MainActor () -> Void) -> NSMenuItem {
        ClosureMenuItem(title: title, systemImage: symbol, handler: action)
    }
}
