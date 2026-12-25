import FlaccyCore
import FlaccyEngine
import UIKit

/// An artist: their face, what is here by them, and a button that plays all of it.
final class TVArtistViewController: TVLibraryPage {

    private nonisolated enum Section: Hashable, Sendable {
        case head
        case shelf(ReleaseKind)
        case appearsOn
    }

    private nonisolated enum Item: Hashable, Sendable {
        case head
        case album(isCredited: Bool, String)
    }

    private let artist: String
    private var library: ArtistPageLibrary?
    private var albums: [Item: Album] = [:]
    private var data: UICollectionViewDiffableDataSource<Section, Item>?
    private var working: Task<Void, Never>?

    init(artist: String) {
        self.artist = artist
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func makeLayout() -> UICollectionViewLayout {
        TVLayout.page { [weak self] index, _ in
            guard self?.data?.sectionIdentifier(for: index) == .head else { return TVLayout.grid(header: true) }
            return TVLayout.rows(height: TVHomeHeroCell.height)
        }
    }

    override func viewDidLoad() {
        collection.register(TVPosterCell.self, forCellWithReuseIdentifier: TVPosterCell.reuseID)
        collection.register(TVHomeHeroCell.self, forCellWithReuseIdentifier: TVHomeHeroCell.reuseID)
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
        collection.contentInset.top = 20
    }

    private static func title(of section: Section) -> String {
        switch section {
        case .head: ""
        case .shelf(.album): String(localized: "Albums")
        case .shelf: String(localized: "Singles & EPs")
        case .appearsOn: String(localized: "Appears On")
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
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        albums = [:]
        if !library.owned.isEmpty {
            snapshot.appendSections([.head])
            snapshot.appendItems([.head])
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
        let known = Set(data?.snapshot().itemIdentifiers ?? [])
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { known.contains($0) })
        data?.apply(snapshot, animatingDifferences: false)
        showStatus()
        guard isFirst else { return }
        TVRouter.shared.light(lead)
        setNeedsFocusUpdate()
    }

    override var lead: TVCover.Key? {
        (library?.credited.first ?? library?.appearsOn.first).map(TVCover.Key.init)
    }

    override var emptyWords: TVLibraryState.Words? {
        guard let library, library.owned.isEmpty else { return nil }
        return .init(
            symbol: "music.microphone", title: String(localized: "\(artist) is gone"), body: String(localized: "It was removed from your library."),
            actions: [.init(title: String(localized: "Back"), symbol: "chevron.backward") { [weak self] in
                self?.navigationController?.popViewController(animated: true)
            }]
        )
    }

    private func cell(in view: UICollectionView, at index: IndexPath, for item: Item) -> UICollectionViewCell? {
        guard item != .head else {
            let cell = view.dequeueReusableCell(withReuseIdentifier: TVHomeHeroCell.reuseID, for: index)
            if let library { (cell as? TVHomeHeroCell)?.show(head(of: library)) }
            return cell
        }
        let cell = view.dequeueReusableCell(withReuseIdentifier: TVPosterCell.reuseID, for: index)
        if let content = poster(for: item) { (cell as? TVPosterCell)?.show(content) }
        return cell
    }

    private func poster(for item: Item) -> TVPosterCell.Content? {
        guard let album = albums[item] else { return nil }
        let isOwn = ArtistNames.key(album.artist) == ArtistNames.key(artist)
        return .init(cover: .album(album), title: album.title, subtitle: isOwn ? album.year.map { String($0.prefix(4)) } : album.artist)
    }

    private func head(of library: ArtistPageLibrary) -> TVHomeHeroCell.Content {
        let songs = library.owned
        let context = PlaybackContext(kind: .mix, id: "artist:\(ArtistNames.key(artist))", title: artist, subtitle: "")
        return .init(
            cover: .artist(artist, album: (library.credited.first ?? library.appearsOn.first).map(TVCover.Key.init)), isRound: true,
            kicker: String(localized: "Artist"), title: artist,
            subtitle: PlaylistCopy.summary(songs: songs.count, seconds: library.totalSeconds, missing: 0), detail: nil,
            actions: [
                .init(title: HomeCopy.play, symbol: "play.fill") { TVPlay.start(songs, context: context) },
                .init(title: HomeCopy.shuffle, symbol: "shuffle") { TVPlay.start(songs, context: context, shuffled: true) },
                .init(title: HomeCopy.radio, symbol: "dot.radiowaves.left.and.right") { [artist] in TVPlay.station(seedArtist: artist) },
            ]
        )
    }

    override func cover(at index: IndexPath) -> TVCover? {
        data?.itemIdentifier(for: index).flatMap(poster)?.cover
    }

    override func mayFocus(at index: IndexPath) -> Bool {
        data?.itemIdentifier(for: index) != .head
    }

    override func open(at index: IndexPath) {
        guard let item = data?.itemIdentifier(for: index), let album = albums[item] else { return }
        TVRouter.shared.open(album)
    }

    override func menu(at index: IndexPath) -> UIMenu? {
        guard let item = data?.itemIdentifier(for: index), let album = albums[item] else { return nil }
        return TVTrackMenu.menu(for: album, leavesOutArtist: true)
    }
}
