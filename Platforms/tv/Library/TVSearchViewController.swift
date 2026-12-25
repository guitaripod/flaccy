import FlaccyCore
import FlaccyEngine
import UIKit

/// Search over the library, with the Apple TV's own keyboard, dictation and the iPhone's keyboard over it.
final class TVSearchViewController: TVLibraryPage, UISearchResultsUpdating {

    private nonisolated enum Section: Int, Hashable, Sendable {
        case artists, albums, songs, playlists
    }

    private nonisolated enum Item: Hashable, Sendable {
        case artist(String)
        case album(String)
        case song(String)
        case playlist(Int64)
    }

    private nonisolated struct Found: Sendable {
        var artists: [String] = []
        var albums: [Album] = []
        var songs: [Track] = []
        var playlists: [PlaylistItem] = []
        var faces: [String: TVCover.Key] = [:]

        var isEmpty: Bool { artists.isEmpty && albums.isEmpty && songs.isEmpty && playlists.isEmpty }
    }

    private nonisolated static let shelfLimit = 18
    private nonisolated static let songLimit = 30
    private var query = ""
    private var found = Found()
    private var hasSearched = false
    private var working: Task<Void, Never>?
    private var data: UICollectionViewDiffableDataSource<Section, Item>?

    /// The page with the search field over it.
    static func makeSearch() -> UISearchController {
        let results = TVSearchViewController()
        let search = UISearchController(searchResultsController: results)
        search.searchResultsUpdater = results
        search.searchBar.placeholder = String(localized: "Artists, albums, songs, playlists")
        search.view.backgroundColor = .clear
        return search
    }

    override var sources: [Notification.Name] {
        [AudioPlayer.trackDidChange, AudioPlayer.playbackStateDidChange, LovedTracksService.didChange, RemoteAvailability.didChange]
    }

    override func makeLayout() -> UICollectionViewLayout {
        TVLayout.page { [weak self] index, _ in
            guard self?.data?.sectionIdentifier(for: index) == .songs else { return TVLayout.shelf() }
            return TVLayout.rows(height: TVMetrics.trackRowHeight, spacing: 6, header: true)
        }
    }

    override func viewDidLoad() {
        collection.register(TVPosterCell.self, forCellWithReuseIdentifier: TVPosterCell.reuseID)
        collection.register(TVTrackCell.self, forCellWithReuseIdentifier: TVTrackCell.reuseID)
        collection.register(TVHeaderView.self, forSupplementaryViewOfKind: TVHeaderView.kind, withReuseIdentifier: TVHeaderView.reuseID)
        let data = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collection) { [weak self] view, index, item in
            self?.cell(in: view, at: index, for: item)
        }
        data.supplementaryViewProvider = { [weak self] view, kind, index in
            let header = view.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: TVHeaderView.reuseID, for: index)
            if let section = self?.data?.sectionIdentifier(for: index.section) { (header as? TVHeaderView)?.show(Self.title(of: section)) }
            return header
        }
        self.data = data
        super.viewDidLoad()
        NotificationCenter.default.addObserver(self, selector: #selector(focusMoved(_:)), name: UIFocusSystem.didUpdateNotification, object: nil)
    }

    /// The page arrives after the focus has come to rest on its tab, so where that is has to be asked once.
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        leadToKeyboard(from: UIFocusSystem.focusSystem(for: view)?.focusedItem as? UIView)
    }

    @objc private func focusMoved(_ note: Notification) {
        let context = note.userInfo?[UIFocusSystem.focusUpdateContextUserInfoKey] as? UIFocusUpdateContext
        leadToKeyboard(from: context?.nextFocusedView)
    }

    /// Coming down from the tabs leads to the keyboard, since that is what the person came for, and to the shelves only from
    /// there: while the tabs have the focus the shelves cannot take it.
    private func leadToKeyboard(from focused: UIView?) {
        guard let focused else { return }
        collection.isUserInteractionEnabled = !sequence(first: focused, next: \.superview).contains { $0 is UITabBar }
    }

    /// Going up from the keyboard, the system finds the first shelf under it before it finds the tabs above.
    override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
        guard context.focusHeading == .up, context.nextFocusedView?.isDescendant(of: collection) == true,
              context.previouslyFocusedView?.isDescendant(of: collection) == false
        else { return super.shouldUpdateFocus(in: context) }
        TVRouter.shared.root?.tabs?.focusOnTabs()
        return false
    }

    private static func title(of section: Section) -> String {
        switch section {
        case .artists: String(localized: "Artists")
        case .albums: String(localized: "Albums")
        case .songs: String(localized: "Songs")
        case .playlists: String(localized: "Playlists")
        }
    }

    func updateSearchResults(for searchController: UISearchController) {
        let typed = searchController.searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard typed != query else { return }
        query = typed
        refresh()
    }

    override func refresh() {
        working?.cancel()
        let typed = query
        let albums = Library.shared.albums
        let tracks = Library.shared.allTracks
        let roster = Library.shared.artistRoster
        working = Task { [weak self] in
            if typed.isEmpty {
                let found = await Self.start(albums: albums, roster: roster)
                guard !Task.isCancelled else { return }
                self?.hasSearched = false
                self?.show(found)
                return
            }
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let found = await Self.find(typed, albums: albums, tracks: tracks, roster: roster)
            guard !Task.isCancelled else { return }
            self?.hasSearched = true
            self?.show(found)
        }
    }

    /// What waits under the field before anything is typed: the artists with the most music, and today's albums from all over
    /// the library, so that a remote without a keyboard has somewhere to go as well.
    @concurrent
    private static func start(albums: [Album], roster: ArtistRoster) async -> Found {
        var found = Found()
        let known = TVHomeShelves.artists(albums: albums, roster: roster)
        var seen = Set<String>()
        found.artists = known.map(\.name).filter { seen.insert($0).inserted }
        for artist in known { found.faces[artist.name] = artist.cover.lead }
        found.albums = TVHomeShelves.rediscover(albums: albums, feed: .empty, day: Int(Date.now.timeIntervalSinceReferenceDate / 86400))
        return found
    }

    @concurrent
    private static func find(_ text: String, albums: [Album], tracks: [Track], roster: ArtistRoster) async -> Found {
        let query = LibrarySearch.Query(text)
        var found = Found()
        let artists = LibraryListing.artists(albums: albums, roster: roster).map(\.name).filter { query.matches(haystack: LibrarySearch.haystack([$0])) }
        var seen = Set<String>()
        found.artists = Array(artists.filter { seen.insert($0).inserted }.prefix(shelfLimit))
        found.albums = Array(albums.filter { query.matches(haystack: LibrarySearch.haystack([$0.title, $0.artist])) }.prefix(shelfLimit))
        var paths = Set<URL>()
        let songs = tracks.filter { query.matches(haystack: LibrarySearch.haystack([$0.title, $0.artist, $0.albumTitle])) }
        let titled = songs.filter { query.matches(haystack: LibrarySearch.haystack([$0.title])) }
        found.songs = Array((titled + songs).filter { paths.insert($0.fileURL).inserted }.prefix(songLimit))
        found.playlists = Array(LibraryListing.playlists().filter { query.matches(haystack: LibrarySearch.haystack([$0.name])) }.prefix(shelfLimit))
        for name in found.artists {
            let (credited, appearsOn) = AlbumLookup.records(of: name, in: albums)
            found.faces[name] = (credited.first ?? appearsOn.first).map(TVCover.Key.init)
        }
        return found
    }

    private func show(_ found: Found) {
        self.found = found
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        func add(_ section: Section, _ items: [Item]) {
            guard !items.isEmpty else { return }
            snapshot.appendSections([section])
            snapshot.appendItems(items)
        }
        add(.artists, found.artists.map(Item.artist))
        add(.albums, found.albums.map { .album($0.id) })
        add(.songs, found.songs.map { .song($0.fileURL.absoluteString) })
        add(.playlists, found.playlists.map { .playlist($0.id) })
        let known = Set(data?.snapshot().itemIdentifiers ?? [])
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { known.contains($0) })
        data?.apply(snapshot, animatingDifferences: false)
        showStatus()
    }

    override var emptyWords: TVLibraryState.Words? {
        guard hasSearched, found.isEmpty else { return nil }
        return .init(
            symbol: "magnifyingglass", title: String(localized: "No Results"), body: String(localized: "Nothing in your library matches “\(query)”.")
        )
    }

    private func cell(in view: UICollectionView, at index: IndexPath, for item: Item) -> UICollectionViewCell? {
        if case .song(let path) = item {
            let cell = view.dequeueReusableCell(withReuseIdentifier: TVTrackCell.reuseID, for: index)
            if let track = song(path) {
                (cell as? TVTrackCell)?.show(.init(
                    track, cover: .album(.init(title: track.albumTitle, artist: track.credit)),
                    subtitle: [track.artist, track.albumTitle].filter { !$0.isEmpty }.joinedByDots()
                ))
            }
            return cell
        }
        let cell = view.dequeueReusableCell(withReuseIdentifier: TVPosterCell.reuseID, for: index)
        if let content = poster(for: item) { (cell as? TVPosterCell)?.show(content) }
        return cell
    }

    private func song(_ path: String) -> Track? { found.songs.first { $0.fileURL.absoluteString == path } }

    private func poster(for item: Item) -> TVPosterCell.Content? {
        switch item {
        case .artist(let name): return .init(cover: .artist(name, album: found.faces[name]), title: name, subtitle: nil, isRound: true)
        case .album(let id):
            return found.albums.first { $0.id == id }.map { .init(cover: .album($0), title: $0.title, subtitle: $0.artist) }
        case .playlist(let id):
            return found.playlists.first { $0.id == id }.map {
                .init(cover: .symbol("music.note.list", seed: $0.name), title: $0.name, subtitle: HomeCopy.songCount($0.trackCount))
            }
        case .song: return nil
        }
    }

    override func open(at index: IndexPath) {
        switch data?.itemIdentifier(for: index) {
        case .artist(let name): TVRouter.shared.openArtist(name)
        case .album(let id): found.albums.first { $0.id == id }.map(TVRouter.shared.open)
        case .playlist(let id): found.playlists.first { $0.id == id }.map { TVRouter.shared.open(.playlist(id: $0.id, name: $0.name)) }
        case .song(let path):
            guard let place = found.songs.firstIndex(where: { $0.fileURL.absoluteString == path }) else { return }
            TVPlay.start(found.songs, at: place, context: nil)
        case nil: break
        }
    }

    override func menu(at index: IndexPath) -> UIMenu? {
        switch data?.itemIdentifier(for: index) {
        case .song(let path): song(path).map { TVTrackMenu.menu(for: $0) }
        case .album(let id): found.albums.first { $0.id == id }.map { TVTrackMenu.menu(for: $0) }
        case .artist(let name): TVTrackMenu.menu(forArtist: name)
        case .playlist, nil: nil
        }
    }
}
