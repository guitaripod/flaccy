import FlaccyCore
import FlaccyEngine
import UIKit

/// An artist: their face, the songs the world and the person play most, every song held by them, their records,
/// who else fans like, and what MusicBrainz, Wikipedia and Last.fm know of them. The library renders at once;
/// the rest folds in, section by section, as `ArtistPageLoader` answers, without moving the focus.
final class TVArtistViewController: TVLibraryPage {

    private nonisolated enum Section: Hashable, Sendable {
        case head
        case topSongs
        case allSongs
        case featured
        case shelf(ReleaseKind)
        case appearsOn
        case similar
        case listening
        case about
    }

    private nonisolated enum SongList: Hashable, Sendable {
        case top
        case all
    }

    private nonisolated enum Feature: Hashable, Sendable {
        case latest
        case favourite
    }

    private nonisolated enum Item: Hashable, Sendable {
        case head
        case song(SongList, URL)
        case album(isCredited: Bool, String)
        case feature(Feature)
        case similar(String)
        case listening
        case about
    }

    private let artist: String
    private let seedMBID: String?
    private var library: ArtistPageLibrary?
    private var albums: [Item: Album] = [:]
    private var tracks: [Item: Track] = [:]
    private var topSongs: [Track] = []
    private var songsState = ArtistSongsState()
    private var listening: ArtistListening?
    private var popularNames: [String]?
    private var tags: [String] = []
    private var similar: [String] = []
    private var lastFMBio: String?
    private var reach: (listeners: Int, plays: Int)?
    private var record: ArtistProfileRecord?
    private var data: UICollectionViewDiffableDataSource<Section, Item>?
    private var working: Task<Void, Never>?
    private var arrivals: Task<Void, Never>?
    private var patience: Task<Void, Never>?
    private var hasHadFocus = false
    private var hasLit = false

    init(artist: String) {
        self.artist = Library.shared.artistName(for: artist)
        self.seedMBID = ArtistProfileService.shared.stored(artist: self.artist, mbid: nil)?.profile?.mbid
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    isolated deinit {
        working?.cancel()
        arrivals?.cancel()
        patience?.cancel()
    }

    /// The hero's first button, until the focus has been anywhere on the page.
    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        guard !hasHadFocus, !collection.isHidden, let hero = data?.indexPath(for: .head),
              let cell = collection.cellForItem(at: hero) else {
            return super.preferredFocusEnvironments
        }
        return [cell]
    }

    override var isWaiting: Bool { library == nil }

    override func makeLayout() -> UICollectionViewLayout {
        TVLayout.page { [weak self] index, _ in
            guard let section = self?.data?.sectionIdentifier(for: index) else { return TVLayout.grid(header: true) }
            switch section {
            case .head: return TVLayout.rows(height: TVHomeHeroCell.height)
            case .topSongs, .allSongs: return TVLayout.rows(height: TVMetrics.trackRowHeight, header: true)
            case .featured, .similar: return TVLayout.shelf()
            case .listening: return TVLayout.rows(height: 150, header: true)
            case .about: return TVLayout.rows(height: 380, header: true)
            case .shelf, .appearsOn: return TVLayout.grid(header: true)
            }
        }
    }

    override func viewDidLoad() {
        collection.register(TVPosterCell.self, forCellWithReuseIdentifier: TVPosterCell.reuseID)
        collection.register(TVHomeHeroCell.self, forCellWithReuseIdentifier: TVHomeHeroCell.reuseID)
        collection.register(TVTrackCell.self, forCellWithReuseIdentifier: TVTrackCell.reuseID)
        collection.register(TVArtistInfoCell.self, forCellWithReuseIdentifier: TVArtistInfoCell.reuseID)
        collection.register(TVHeaderView.self, forSupplementaryViewOfKind: TVHeaderView.kind, withReuseIdentifier: TVHeaderView.reuseID)
        let data = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collection) { [weak self] view, index, item in
            self?.cell(in: view, at: index, for: item)
        }
        data.supplementaryViewProvider = { [weak self] view, kind, index in
            let header = view.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: TVHeaderView.reuseID, for: index)
            if let section = self?.data?.sectionIdentifier(for: index.section) {
                (header as? TVHeaderView)?.show(self?.title(of: section) ?? "")
            }
            return header
        }
        self.data = data
        super.viewDidLoad()
        collection.contentInset.top = 20
    }

    private func title(of section: Section) -> String {
        switch section {
        case .head: ""
        case .topSongs: songsState.title
        case .allSongs: String(localized: "All Songs")
        case .featured: String(localized: "Featured")
        case .shelf(.album): String(localized: "Albums")
        case .shelf: String(localized: "Singles & EPs")
        case .appearsOn: String(localized: "Appears On")
        case .similar: String(localized: "Fans Also Like")
        case .listening: String(localized: "You & \(artist)")
        case .about: String(localized: "About")
        }
    }

    override func refresh() {
        let albums = Library.shared.albums
        working?.cancel()
        working = Task { [weak self, artist] in
            let library = await Task.detached(priority: .userInitiated) { ArtistPageLibrary(artist: artist, among: albums) }.value
            guard !Task.isCancelled else { return }
            self?.show(library)
        }
    }

    private func show(_ library: ArtistPageLibrary) {
        let isFirst = self.library == nil
        self.library = library
        if let listening { songsState.receive(mine: library.yourTop(listening)) }
        if let popularNames { songsState.receive(popular: library.popular(popularNames)) }
        render()
        startArrivals()
        guard isFirst else { return }
        TVRouter.shared.light(lead)
        setNeedsFocusUpdate()
    }

    /// Every lookup at once; each answer folds into its section as it lands, and Last.fm's popular songs get
    /// `ArtistSongsState.patience` before the list settles on what is known, so it never reorders under the focus.
    private func startArrivals() {
        guard arrivals == nil, let library else { return }
        let records = library.credited.sorted { $0.tracks.count > $1.tracks.count }.map(\.title)
        arrivals = Task { [weak self, artist, seedMBID, records] in
            let stream = ArtistPageLoader.arrivals(artist: artist, mbid: seedMBID ?? self?.record?.profile?.mbid, records: records)
            for await arrival in stream {
                guard !Task.isCancelled, let self else { return }
                self.receive(arrival)
            }
        }
        patience = Task { [weak self] in
            try? await Task.sleep(for: ArtistSongsState.patience)
            guard !Task.isCancelled, let self, !songsState.answered else { return }
            songsState.stopWaiting()
            render()
        }
    }

    private func receive(_ arrival: ArtistPageArrival) {
        switch arrival {
        case .listening(let history):
            listening = history
            if let library { songsState.receive(mine: library.yourTop(history)) }
        case .popular(let names):
            patience?.cancel()
            popularNames = names
            if let library { songsState.receive(popular: library.popular(names)) }
        case .tags(let names):
            tags = names
        case .similar(let names):
            similar = names
        case .lastFM(let bio, let listeners, let plays):
            lastFMBio = bio
            reach = listeners.map { ($0, plays ?? 0) }
        case .profile(let answer):
            record = answer
        }
        render()
    }

    private func render() {
        guard let library else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        albums = [:]
        tracks = [:]
        topSongs = songsState.songs(owned: library.owned, listening: listening).map(\.track)
        if !library.owned.isEmpty {
            snapshot.appendSections([.head])
            snapshot.appendItems([.head])
        }
        if !songsState.popular.isEmpty || !songsState.mine.isEmpty, !topSongs.isEmpty {
            snapshot.appendSections([.topSongs])
            for track in topSongs {
                let item = Item.song(.top, track.fileURL)
                guard tracks[item] == nil else { continue }
                tracks[item] = track
                snapshot.appendItems([item])
            }
        }
        if !library.owned.isEmpty {
            snapshot.appendSections([.allSongs])
            for track in library.owned {
                let item = Item.song(.all, track.fileURL)
                guard tracks[item] == nil else { continue }
                tracks[item] = track
                snapshot.appendItems([item])
            }
        }
        var featuredAlbums: [(Feature, Album)] = []
        var seenFeatured: Set<String> = []
        for (feature, album) in [(Feature.latest, library.latest), (.favourite, library.favourite)] {
            guard let album, seenFeatured.insert(album.id).inserted else { continue }
            featuredAlbums.append((feature, album))
        }
        if featuredAlbums.count > 1 {
            snapshot.appendSections([.featured])
            for (feature, album) in featuredAlbums {
                let item = Item.feature(feature)
                albums[item] = album
                snapshot.appendItems([item])
            }
        }
        let short = library.credited.filter { [.single, .ep].contains(library.kind(of: $0)) }
        let full = library.credited.filter { ![.single, .ep].contains(library.kind(of: $0)) }
        for (section, list) in [(Section.shelf(.album), full), (.shelf(.single), short), (.appearsOn, library.appearsOn)] where !list.isEmpty {
            snapshot.appendSections([section])
            for album in list {
                let item = Item.album(isCredited: section != .appearsOn, album.id)
                guard albums[item] == nil else { continue }
                albums[item] = album
                snapshot.appendItems([item])
            }
        }
        if !similar.isEmpty {
            snapshot.appendSections([.similar])
            var seen: Set<String> = []
            for name in similar where seen.insert(name).inserted {
                snapshot.appendItems([.similar(name)])
            }
        }
        if let listening, listening.plays > 0 {
            snapshot.appendSections([.listening])
            snapshot.appendItems([.listening])
        }
        if aboutContent != nil {
            snapshot.appendSections([.about])
            snapshot.appendItems([.about])
        }
        let known = Set(data?.snapshot().itemIdentifiers ?? [])
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { known.contains($0) })
        data?.apply(snapshot, animatingDifferences: false)
        showStatus()
        lightFirst()
    }

    /// The screen takes the hero's colours before the focus has moved anywhere.
    private func lightFirst() {
        guard !hasLit, let library else { return }
        hasLit = true
        TVRouter.shared.light((library.credited.first ?? library.appearsOn.first).map(TVCover.Key.init))
    }

    override var lead: TVCover.Key? {
        (library?.credited.first ?? library?.appearsOn.first).map(TVCover.Key.init)
    }

    override var emptyWords: TVLibraryState.Words? {
        guard let library, library.owned.isEmpty else { return nil }
        return .init(
            symbol: "music.microphone", title: String(localized: "\(artist) is gone"),
            body: String(localized: "It was removed from your library."),
            actions: [.init(title: String(localized: "Back"), symbol: "chevron.backward") { [weak self] in
                self?.navigationController?.popViewController(animated: true)
            }]
        )
    }

    private var profile: ArtistProfile? { record?.profile }

    /// The About block: the story, then the facts MusicBrainz and Last.fm know, or nil when nobody has answered.
    private var aboutContent: TVArtistInfoCell.Content? {
        let genres = (profile?.genres).flatMap { $0.isEmpty ? nil : $0 } ?? Array(tags.prefix(ArtistProfile.genreLimit))
        let facts = ArtistPageCopy.facts(profile: profile, genres: genres, reach: reach)
        var paragraphs: [String] = []
        if let story = record?.story?.text, !story.isEmpty { paragraphs.append(story) }
        if let bio = lastFMBio, !bio.isEmpty, record?.story == nil { paragraphs.append(bio) }
        if let source = ArtistPageCopy.sources(profile: profile != nil, story: record?.story != nil, lastFM: reach != nil) {
            paragraphs.append(source)
        }
        guard !paragraphs.isEmpty || !facts.isEmpty else { return nil }
        return .init(heading: String(localized: "About"), paragraphs: paragraphs, facts: facts)
    }

    /// The listening block: how the person stands with the artist, and the first play and peak year that tell it.
    private var listeningContent: TVArtistInfoCell.Content? {
        guard let listening, let standing = ArtistPageCopy.standing(listening) else { return nil }
        var paragraphs = [standing]
        if let story = ArtistPageCopy.story(listening) { paragraphs.append(story) }
        let heardFacts = listening.facts(owned: library?.ownedLengths ?? [])
        let facts = [
            ArtistPageCopy.Fact(label: String(localized: "Plays"), value: ArtistPageCopy.plays(heardFacts.plays)),
            ArtistPageCopy.Fact(label: String(localized: "Listened"), value: ArtistPageCopy.listened(heardFacts.seconds)),
            ArtistPageCopy.Fact(label: String(localized: "Of Their Songs Heard"), value: "\(heardFacts.heard.formatted()) / \(heardFacts.owned.formatted())"),
        ]
        return .init(heading: nil, paragraphs: paragraphs, facts: facts)
    }

    private func cell(in view: UICollectionView, at index: IndexPath, for item: Item) -> UICollectionViewCell? {
        switch item {
        case .head:
            let cell = view.dequeueReusableCell(withReuseIdentifier: TVHomeHeroCell.reuseID, for: index)
            if let library { (cell as? TVHomeHeroCell)?.show(head(of: library)) }
            return cell
        case .song:
            let cell = view.dequeueReusableCell(withReuseIdentifier: TVTrackCell.reuseID, for: index)
            cell.semanticContentAttribute = .playback
            if let track = tracks[item] { (cell as? TVTrackCell)?.show(trackContent(track, for: item)) }
            return cell
        case .listening, .about:
            let cell = view.dequeueReusableCell(withReuseIdentifier: TVArtistInfoCell.reuseID, for: index)
            if let content = item == .listening ? listeningContent : aboutContent { (cell as? TVArtistInfoCell)?.show(content) }
            return cell
        default:
            let cell = view.dequeueReusableCell(withReuseIdentifier: TVPosterCell.reuseID, for: index)
            if let content = poster(for: item) { (cell as? TVPosterCell)?.show(content) }
            return cell
        }
    }

    /// A song as this page shows it: its number where the list is the artist's own songs, its album where the
    /// song comes from another artist's record, and its album title wherever the song stands in a top list.
    private func trackContent(_ track: Track, for item: Item) -> TVTrackCell.Content {
        let albumCover = TVCover.album(.init(title: track.albumTitle, artist: track.credit))
        switch item {
        case .song(.all, _):
            return .init(track, number: track.trackNumber > 0 ? track.trackNumber.formatted() : nil, cover: albumCover,
                         subtitle: albumIsOther(track) ? track.albumTitle : nil)
        case .song(.top, _):
            return .init(track, cover: albumCover, subtitle: track.albumTitle)
        default:
            return .init(track, cover: albumCover, subtitle: track.albumTitle)
        }
    }

    /// Whether `track` stands on a record credited to someone else, so its album title says where it came from.
    private func albumIsOther(_ track: Track) -> Bool {
        ArtistNames.key(track.credit) != ArtistNames.key(artist)
    }

    private func poster(for item: Item) -> TVPosterCell.Content? {
        switch item {
        case .album:
            guard let album = albums[item] else { return nil }
            let isOwn = ArtistNames.key(album.artist) == ArtistNames.key(artist)
            return .init(
                cover: .album(album), title: album.title,
                subtitle: isOwn ? album.year.map { String($0.prefix(4)) } : album.artist,
                hint: String(localized: "Go to Album")
            )
        case .feature(let feature):
            guard let album = albums[item] else { return nil }
            return .init(
                cover: .album(album), title: album.title,
                subtitle: feature == .latest ? String(localized: "Latest Release") : String(localized: "Your Most Played"),
                hint: String(localized: "Go to Album")
            )
        case .similar(let name):
            return .init(
                cover: .artist(name, album: nil), title: name,
                subtitle: nil, isRound: true, hint: String(localized: "Go to Artist")
            )
        default:
            return nil
        }
    }

    private func head(of library: ArtistPageLibrary) -> TVHomeHeroCell.Content {
        let songs = library.owned
        let context = PlaybackContext(kind: .mix, id: "artist:\(ArtistNames.key(artist))", title: artist, subtitle: "")
        let signature = library.favourite ?? library.latest ?? library.credited.first ?? library.appearsOn.first
        return .init(
            cover: .artist(artist, album: signature.map(TVCover.Key.init)), isRound: true,
            kicker: ArtistPageCopy.eyebrow(profile) ?? String(localized: "Artist"), title: artist,
            subtitle: ArtistPageCopy.standing(listening) ?? ArtistPageCopy.metaLine(library),
            detail: ArtistPageCopy.lifeLine(profile),
            actions: [
                .init(title: HomeCopy.play, symbol: "play.fill") { TVPlay.start(songs, context: context) },
                .init(title: HomeCopy.shuffle, symbol: "shuffle") { TVPlay.start(songs, context: context, shuffled: true) },
                .init(title: HomeCopy.radio, symbol: "dot.radiowaves.left.and.right") { [artist] in TVPlay.station(seedArtist: artist) },
            ]
        )
    }

    override func cover(at index: IndexPath) -> TVCover? {
        guard let item = data?.itemIdentifier(for: index) else { return nil }
        if let track = tracks[item] {
            return .album(.init(title: track.albumTitle, artist: track.credit))
        }
        return poster(for: item)?.cover
    }

    override func mayFocus(at index: IndexPath) -> Bool {
        guard let item = data?.itemIdentifier(for: index) else { return true }
        switch item {
        case .head, .listening, .about: return false
        default: return true
        }
    }

    override func collectionView(
        _ collectionView: UICollectionView, didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
        with coordinator: UIFocusAnimationCoordinator
    ) {
        super.collectionView(collectionView, didUpdateFocusIn: context, with: coordinator)
        hasHadFocus = true
        guard context.nextFocusedIndexPath == nil, context.nextFocusedItem is TVButton, let library else { return }
        TVFocusLight.shared.rest(on: .artist(artist, album: (library.credited.first ?? library.appearsOn.first).map(TVCover.Key.init)))
    }

    override func open(at index: IndexPath) {
        guard let item = data?.itemIdentifier(for: index) else { return }
        switch item {
        case .song(let list, _):
            guard let track = tracks[item] else { return }
            let all = list == .top ? topSongs : (library?.owned ?? [])
            guard let position = all.firstIndex(where: { $0.fileURL == track.fileURL }) else { return }
            TVPlay.start(all, at: position, context: PlaybackContext(
                kind: .mix, id: "artist:\(ArtistNames.key(artist))", title: artist, subtitle: ""
            ))
        case .album, .feature:
            if let album = albums[item] { TVRouter.shared.open(album) }
        case .similar(let name):
            TVRouter.shared.openArtist(name)
        case .head, .listening, .about:
            break
        }
    }

    override func menu(at index: IndexPath) -> UIMenu? {
        guard let item = data?.itemIdentifier(for: index) else { return nil }
        switch item {
        case .song:
            return tracks[item].map { TVTrackMenu.menu(for: $0, leavesOutArtist: true) }
        case .album, .feature:
            return albums[item].map { TVTrackMenu.menu(for: $0, leavesOutArtist: true) }
        case .similar(let name):
            return TVTrackMenu.menu(forArtist: name)
        case .head, .listening, .about:
            return nil
        }
    }
}
