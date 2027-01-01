import FlaccyCore
import FlaccyEngine
import UIKit

/// The letters beside a sorted list, which jump to where each begins.
nonisolated struct TVLetters: Sendable {
    var titles: [String] = []
    var starts: [Int] = []

    init() {}

    init(_ names: [String]) {
        for (position, name) in names.enumerated() {
            let letter = LibraryCollation.current.indexLetter(of: name)
            guard letter != titles.last, !titles.contains(letter) else { continue }
            titles.append(letter)
            starts.append(position)
        }
    }

    /// Whether the list is long enough for letters to help.
    var areUseful: Bool { titles.count > 5 && (starts.last ?? 0) > 40 }
}

/// A list of one section, with the letters at its side.
final class TVLetteredData<Item: Hashable & Sendable>: UICollectionViewDiffableDataSource<Int, Item> {

    var letters = TVLetters()

    override func indexTitles(for collectionView: UICollectionView) -> [String]? {
        letters.areUseful ? letters.titles : nil
    }

    override func collectionView(_ collectionView: UICollectionView, indexPathForIndexTitle title: String, at index: Int) -> IndexPath {
        IndexPath(item: letters.starts.indices.contains(index) ? letters.starts[index] : 0, section: 0)
    }
}

/// The line over a grid: how much there is, and the buttons that act on all of it.
final class TVToolbarView: UICollectionReusableView {

    static let reuseID = "toolbar"
    static let height: CGFloat = 108
    private let count = UILabel.tv(font: TVFont.section)
    private let buttons = UIStackView.tv(.horizontal, spacing: 28, alignment: .center, [])
    /// Leads up from the covers on the left to the buttons, which stand at the other end.
    private let towardsButtons = UIFocusGuide()

    override init(frame: CGRect) {
        super.init(frame: frame)
        let spacer = UIView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = UIStackView.tv(.horizontal, spacing: 28, alignment: .center, [count, spacer, buttons])
        addSubview(row)
        row.pin(to: self, insets: .init(top: 0, leading: 0, bottom: 28, trailing: 0))
        addLayoutGuide(towardsButtons)
        NSLayoutConstraint.activate([
            towardsButtons.leadingAnchor.constraint(equalTo: leadingAnchor),
            towardsButtons.trailingAnchor.constraint(equalTo: buttons.leadingAnchor),
            towardsButtons.topAnchor.constraint(equalTo: row.topAnchor),
            towardsButtons.bottomAnchor.constraint(equalTo: row.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ text: String, buttons wanted: [TVButton]) {
        count.text = text
        guard buttons.arrangedSubviews != wanted else { return }
        buttons.arrangedSubviews.forEach { $0.removeFromSuperview() }
        wanted.forEach(buttons.addArrangedSubview)
        towardsButtons.preferredFocusEnvironments = wanted.first.map { [$0] } ?? []
        towardsButtons.isEnabled = !wanted.isEmpty
    }
}

/// A grid of covers under a toolbar, for the albums, the artists and the playlists.
class TVGridPage<Item: Hashable & Sendable>: TVLibraryPage {

    private(set) var data: TVLetteredData<Item>?
    private var toolbarText = ""

    /// The buttons over the grid, made once.
    var toolbarButtons: [TVButton] { [] }

    func poster(for item: Item) -> TVPosterCell.Content? { nil }
    func select(_ item: Item) {}
    func menu(for item: Item) -> UIMenu? { nil }

    override func makeLayout() -> UICollectionViewLayout {
        TVLayout.page { _, _ in
            let section = TVLayout.grid()
            section.boundarySupplementaryItems = [TVLayout.header(height: TVToolbarView.height)]
            return section
        }
    }

    override func viewDidLoad() {
        collection.register(TVPosterCell.self, forCellWithReuseIdentifier: TVPosterCell.reuseID)
        collection.register(TVToolbarView.self, forSupplementaryViewOfKind: TVHeaderView.kind, withReuseIdentifier: TVToolbarView.reuseID)
        let data = TVLetteredData<Item>(collectionView: collection) { [weak self] view, index, item in
            let cell = view.dequeueReusableCell(withReuseIdentifier: TVPosterCell.reuseID, for: index)
            if let content = self?.poster(for: item) { (cell as? TVPosterCell)?.show(content) }
            return cell
        }
        data.supplementaryViewProvider = { [weak self] view, kind, index in
            let bar = view.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: TVToolbarView.reuseID, for: index)
            if let self { (bar as? TVToolbarView)?.show(self.toolbarText, buttons: self.toolbarButtons) }
            return bar
        }
        self.data = data
        super.viewDidLoad()
    }

    /// Shows `items`, said to be `text`, with `letters` beside them.
    func show(_ items: [Item], text: String, letters: TVLetters = TVLetters()) {
        guard let data else { return }
        toolbarText = text
        let known = Set(data.snapshot().itemIdentifiers)
        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([0])
        snapshot.appendItems(items)
        snapshot.reconfigureItems(items.filter { known.contains($0) })
        data.letters = letters
        data.apply(snapshot, animatingDifferences: false)
        for case let bar as TVToolbarView in collection.visibleSupplementaryViews(ofKind: TVHeaderView.kind) {
            bar.show(text, buttons: toolbarButtons)
        }
    }

    override func cover(at index: IndexPath) -> TVCover? {
        data?.itemIdentifier(for: index).flatMap(poster)?.cover
    }

    override func open(at index: IndexPath) {
        if let item = data?.itemIdentifier(for: index) { select(item) }
    }

    override func menu(at index: IndexPath) -> UIMenu? {
        data?.itemIdentifier(for: index).flatMap(menu)
    }
}

/// Every album, in the order the person picks.
final class TVAlbumsViewController: TVGridPage<Album> {

    private nonisolated enum Order: String, CaseIterable, Sendable {
        case title, artist, year, recentlyAdded

        var name: String {
            switch self {
            case .title: String(localized: "Title")
            case .artist: String(localized: "Artist")
            case .year: String(localized: "Year")
            case .recentlyAdded: String(localized: "Recently Added")
            }
        }

        var symbol: String {
            switch self {
            case .title: "textformat.abc"
            case .artist: "person"
            case .year: "calendar"
            case .recentlyAdded: "calendar.badge.plus"
            }
        }
    }

    private static let orderKey = "flaccy.tv.albumOrder"
    private var order = UserDefaults.standard.string(forKey: orderKey).flatMap(Order.init(rawValue:)) ?? .title
    private var working: Task<Void, Never>?
    private lazy var sortButton: TVButton = {
        let button = TVButton(order.name, symbol: "arrow.up.arrow.down")
        button.accessibilityLabel = String(localized: "Sort albums")
        button.showsMenuAsPrimaryAction = true
        return button
    }()
    private lazy var shuffleButton = TVButton(HomeCopy.shuffleLibrary, symbol: "shuffle") { TVPlay.shuffleLibrary() }

    private lazy var songsButton = TVButton(String(localized: "All Songs"), symbol: "music.note") {
        TVRouter.shared.push(TVSongsViewController())
    }

    override var toolbarButtons: [TVButton] { [songsButton, sortButton, shuffleButton] }

    override func viewDidLoad() {
        super.viewDidLoad()
        makeMenu()
    }

    private func makeMenu() {
        sortButton.set(order.name, symbol: "arrow.up.arrow.down")
        sortButton.menu = UIMenu(title: String(localized: "Sort By"), options: .singleSelection, children: Order.allCases.map { choice in
            UIAction(title: choice.name, image: UIImage(systemName: choice.symbol), state: choice == order ? .on : .off) { [weak self] _ in
                self?.sort(by: choice)
            }
        })
    }

    private func sort(by choice: Order) {
        guard choice != order else { return }
        order = choice
        UserDefaults.standard.set(choice.rawValue, forKey: Self.orderKey)
        makeMenu()
        refresh()
        collection.setContentOffset(CGPoint(x: 0, y: -collection.adjustedContentInset.top), animated: false)
    }

    override func refresh() {
        let albums = Library.shared.albums
        let order = order
        working?.cancel()
        working = Task { [weak self] in
            let (sorted, letters) = await Self.sorted(albums, by: order)
            guard !Task.isCancelled else { return }
            self?.show(sorted, text: String(localized: "\(sorted.count) albums"), letters: letters)
        }
    }

    @concurrent
    private static func sorted(_ albums: [Album], by order: Order) async -> ([Album], TVLetters) {
        let collation = LibraryCollation.current
        switch order {
        case .title:
            let sorted = collation.sorted(albums) { [$0.title, $0.artist] }
            return (sorted, TVLetters(sorted.map(\.title)))
        case .artist:
            let sorted = collation.sorted(albums) { [$0.artist, $0.year ?? "", $0.title] }
            return (sorted, TVLetters(sorted.map(\.artist)))
        case .year:
            let byTitle = collation.sorted(albums) { [$0.title] }
            return (stable(byTitle) { $0.year.flatMap { Int($0.prefix(4)) } ?? 0 }, TVLetters())
        case .recentlyAdded:
            return (stable(albums, key: arrival(in: arrivals())), TVLetters())
        }
    }

    /// The day each song came into the library, by its path.
    private nonisolated static func arrivals() -> [String: Date] {
        let known = (try? DatabaseManager.shared.fetchTrackDateAddedByPath()) ?? []
        return Dictionary(known.map { ($0.path, $0.dateAdded) }, uniquingKeysWith: max)
    }

    /// The day an album's newest song came.
    private nonisolated static func arrival(in arrivals: [String: Date]) -> (Album) -> Date {
        { album in
            album.tracks.compactMap { arrivals[LibraryPaths.relativePath(of: $0.fileURL)] }.max() ?? .distantPast
        }
    }

    /// The largest key first; equal ones keep their order.
    private nonisolated static func stable<Key: Comparable>(_ albums: [Album], key: (Album) -> Key) -> [Album] {
        let keys = albums.map(key)
        let order = albums.indices.sorted { (one: Int, other: Int) -> Bool in
            keys[one] == keys[other] ? one < other : keys[one] > keys[other]
        }
        return order.map { albums[$0] }
    }

    override func poster(for item: Album) -> TVPosterCell.Content? {
        let detail = order == .year ? item.year.map { [$0, item.artist].joinedByDots() } ?? item.artist : item.artist
        return .init(cover: .album(item), title: item.title, subtitle: detail, hint: String(localized: "Go to Album"))
    }

    override func select(_ item: Album) {
        TVRouter.shared.open(item)
    }

    override func menu(for item: Album) -> UIMenu? { TVTrackMenu.menu(for: item) }
}

/// Every artist, with a face or the cover of a record.
final class TVArtistsViewController: TVGridPage<String> {

    private var artists: [String: (item: ArtistItem, album: TVCover.Key?)] = [:]
    private var working: Task<Void, Never>?

    override func refresh() {
        let albums = Library.shared.albums
        let roster = Library.shared.artistRoster
        working?.cancel()
        working = Task { [weak self] in
            let (items, covers) = await Self.read(albums, roster: roster)
            guard !Task.isCancelled, let self else { return }
            self.artists = Dictionary(items.map { ($0.name, ($0, covers[ArtistNames.key($0.name)])) }, uniquingKeysWith: { first, _ in first })
            var seen = Set<String>()
            let names = items.map(\.name).filter { seen.insert($0).inserted }
            self.show(names, text: String(localized: "\(names.count) artists"), letters: TVLetters(names))
        }
    }

    @concurrent
    private static func read(_ albums: [Album], roster: ArtistRoster) async -> ([ArtistItem], [String: TVCover.Key]) {
        var covers: [String: TVCover.Key] = [:]
        for album in albums {
            covers[ArtistNames.key(album.artist)] = covers[ArtistNames.key(album.artist)] ?? TVCover.Key(album)
            for track in album.tracks {
                let key = ArtistNames.key(track.artist)
                if covers[key] == nil { covers[key] = TVCover.Key(album) }
            }
        }
        return (LibraryListing.artists(albums: albums, roster: roster), covers)
    }

    override func poster(for item: String) -> TVPosterCell.Content? {
        guard let artist = artists[item] else { return nil }
        let count = artist.item.albumCount
        return .init(
            cover: .artist(item, album: artist.album), title: item,
            subtitle: count > 0 ? String(localized: "\(count) albums") : String(localized: "Appears on \(artist.item.appearanceCount) albums"),
            isRound: true, hint: String(localized: "Go to Artist")
        )
    }

    override func select(_ item: String) {
        TVRouter.shared.openArtist(item)
    }

    override func menu(for item: String) -> UIMenu? { TVTrackMenu.menu(forArtist: item) }
}

/// The person's playlists, the smart ones, and the songs they love.
final class TVPlaylistsViewController: TVGridPage<TVPlaylistsViewController.Entry> {

    nonisolated enum Entry: Hashable, Sendable {
        case loved
        case smart(Int64)
        case playlist(Int64)
    }

    private var posters: [Entry: TVPosterCell.Content] = [:]
    private var names: [Entry: String] = [:]
    private var working: Task<Void, Never>?

    override var sources: [Notification.Name] {
        [ServerSyncLifecycle.changesDidArrive, SmartPlaylistLibrary.didChange, LovedTracksService.didChange, AlbumArtworkCache.didChangeNotification]
    }

    override var emptyWords: TVLibraryState.Words? {
        guard working == nil, data?.snapshot().numberOfItems == 0 else { return nil }
        return .init(
            symbol: "music.note.list", title: String(localized: "No Playlists Yet"),
            body: String(localized: "Playlists you make on your iPhone, iPad, Mac or Linux computer show up here.")
        )
    }

    override func refresh() {
        let library = Library.shared.allTracks
        working?.cancel()
        working = Task { [weak self] in
            let smart = await SmartPlaylistLibrary.items()
            let read = await Self.read(library)
            guard !Task.isCancelled, let self else { return }
            self.adopt(read, smart: smart)
            self.working = nil
            self.showStatus()
        }
    }

    private struct Read: Sendable {
        var loved: [Track]
        var playlists: [(item: PlaylistItem, covers: [TVCover.Key])]
    }

    @concurrent
    private static func read(_ library: [Track]) async -> Read {
        let loved = library.filter { LovedTracksService.shared.isLoved(track: $0) }
        let chosen = (try? DatabaseManager.shared.playlistIdsWithCovers()) ?? []
        let playlists: [(item: PlaylistItem, covers: [TVCover.Key])] = LibraryListing.playlists().map { item in
            if chosen.contains(item.id) { return (item, [TVCover.Key(title: PlaylistCover.title(forPlaylist: item.id), artist: PlaylistCover.artist)]) }
            let tracks = HomeFeedBuilder.playlistTracks(id: item.id, library: library, database: .shared).prefix(60)
            return (item, Self.mosaic(Array(tracks)))
        }
        return Read(loved: loved, playlists: LibraryCollation.current.sorted(playlists) { [$0.item.name] })
    }

    nonisolated static func mosaic(_ tracks: [Track]) -> [TVCover.Key] {
        PlaylistCover.mosaicAlbums(tracks.map { (title: $0.albumTitle, artist: $0.credit) }).map { TVCover.Key(title: $0.title, artist: $0.artist) }
    }

    private func adopt(_ read: Read, smart: [SmartPlaylistItem]) {
        posters = [:]
        names = [:]
        var entries: [Entry] = []
        if !read.loved.isEmpty {
            entries.append(.loved)
            names[.loved] = TVTrackListSource.lovedTitle
            posters[.loved] = .init(
                cover: .symbol("heart.fill", seed: "loved"), title: TVTrackListSource.lovedTitle, subtitle: HomeCopy.songCount(read.loved.count)
            )
        }
        for item in LibraryCollation.current.sorted(smart, by: { [$0.name] }) {
            let entry = Entry.smart(item.id)
            entries.append(entry)
            names[entry] = item.name
            let covers = item.covers.map { TVCover.Key(title: $0.title, artist: $0.artist) }
            posters[entry] = .init(
                cover: covers.isEmpty ? .symbol("gearshape", seed: item.name) : .mosaic(id: "smart:\(item.id)", covers), title: item.name,
                subtitle: HomeCopy.songCount(item.songCount)
            )
        }
        for (item, covers) in read.playlists {
            let entry = Entry.playlist(item.id)
            entries.append(entry)
            names[entry] = item.name
            let cover: TVCover = switch covers.count {
            case 0: .symbol("music.note.list", seed: item.name)
            case 1: .album(covers[0])
            default: .mosaic(id: "playlist:\(item.id)", covers)
            }
            posters[entry] = .init(cover: cover, title: item.name, subtitle: HomeCopy.songCount(item.trackCount))
        }
        show(entries, text: String(localized: "\(entries.count) playlists"))
    }

    override func poster(for item: Entry) -> TVPosterCell.Content? { posters[item] }

    override func select(_ item: Entry) {
        switch item {
        case .loved: TVRouter.shared.open(.loved)
        case .smart(let id): TVRouter.shared.open(.smart(id: id, name: names[item] ?? ""))
        case .playlist(let id): TVRouter.shared.open(.playlist(id: id, name: names[item] ?? ""))
        }
    }
}
