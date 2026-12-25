import FlaccyCore
import FlaccyEngine
import UIKit

/// Home on the TV: what to go on with, big, and under it shelves of what the person played, what was made for them and what is
/// new, all worked out by the same rules as on the iPhone.
final class TVHomeViewController: TVLibraryPage {

    private nonisolated enum Section: Hashable, Sendable {
        case notice
        case hero
        case jumpBackIn
        case madeForYou
        case recentlyAdded
        case onThisDay
        case artists
        case rediscover
    }

    private nonisolated enum Item: Hashable, Sendable {
        case notice
        case hero
        case back(PlaybackContext)
        case mix(String)
        case radio
        case album(section: Int, String)
        case artist(TVHome.Artist)
    }

    private let model = TVHomeModel()
    private var notice: TVNotice?
    private var data: UICollectionViewDiffableDataSource<Section, Item>?
    private var albums: [String: Album] = [:]
    private var hasLit = false
    private var hasHadFocus = false

    /// The hero's first button, until the focus has been anywhere on the page.
    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        guard !hasHadFocus, !collection.isHidden, let hero = data?.indexPath(for: .hero), let cell = collection.cellForItem(at: hero) else {
            return super.preferredFocusEnvironments
        }
        return [cell]
    }

    override var sources: [Notification.Name] { [PurchaseManager.stateDidChange, RemoteAvailability.didChange] }
    private var elsewhere: NSObjectProtocol?

    isolated deinit {
        elsewhere.map(NotificationCenter.default.removeObserver)
    }

    override func viewDidLoad() {
        makeData()
        model.onUpdate = { [weak self] in self?.render() }
        super.viewDidLoad()
        collection.contentInset.top = 20
        elsewhere = NotificationCenter.default.addObserver(forName: PlayOnService.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.showChangedNotice() }
        }
    }

    /// The other devices report themselves often, and only a line that reads differently is worth drawing Home again.
    private func showChangedNotice() {
        guard model.hasLoaded, TVNotice.current()?.content != notice?.content else { return }
        render()
    }

    override func makeLayout() -> UICollectionViewLayout {
        TVLayout.page { [weak self] index, _ in
            guard let sections = self?.data?.snapshot().sectionIdentifiers, sections.indices.contains(index) else { return TVLayout.shelf() }
            switch sections[index] {
            case .notice:
                let section = TVLayout.rows(height: 124)
                section.contentInsets.bottom = 24
                return section
            case .hero: return TVLayout.rows(height: TVHomeHeroCell.height)
            case .jumpBackIn, .madeForYou, .recentlyAdded, .onThisDay, .artists, .rediscover: return TVLayout.shelf()
            }
        }
    }

    private func makeData() {
        collection.register(TVPosterCell.self, forCellWithReuseIdentifier: TVPosterCell.reuseID)
        collection.register(TVHomeHeroCell.self, forCellWithReuseIdentifier: TVHomeHeroCell.reuseID)
        collection.register(TVOptionCell.self, forCellWithReuseIdentifier: TVOptionCell.reuseID)
        collection.register(TVHeaderView.self, forSupplementaryViewOfKind: TVHeaderView.kind, withReuseIdentifier: TVHeaderView.reuseID)
        let data = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collection) { [weak self] view, index, item in
            self?.cell(in: view, at: index, for: item)
        }
        data.supplementaryViewProvider = { [weak self] view, kind, index in
            let header = view.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: TVHeaderView.reuseID, for: index)
            if let section = self?.data?.sectionIdentifier(for: index.section) { (header as? TVHeaderView)?.show(self?.title(of: section) ?? "") }
            return header
        }
        self.data = data
    }

    override func refresh() {
        model.build()
        render()
    }

    private func render() {
        notice = TVNotice.current()
        let feed = model.home.feed
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        guard model.hasLoaded, !Library.shared.albums.isEmpty else {
            data?.apply(snapshot, animatingDifferences: false)
            return
        }
        albums = [:]
        if notice != nil {
            snapshot.appendSections([.notice])
            snapshot.appendItems([.notice])
        }
        if feed.hero != .empty {
            snapshot.appendSections([.hero])
            snapshot.appendItems([.hero])
        }
        if feed.jumpBackIn.count >= HomeComposer.minimumJumpBackIn {
            snapshot.appendSections([.jumpBackIn])
            snapshot.appendItems(feed.jumpBackIn.map { .back($0.context) })
        }
        let mixes = feed.mixes.filter { feed.hero != .upNext || $0.id != feed.upNext?.mix.id }
        if Library.shared.holdsOwnMusic, !mixes.isEmpty || feed.hero == .resume {
            snapshot.appendSections([.madeForYou])
            snapshot.appendItems([.radio] + mixes.map { .mix($0.id) })
        }
        appendAlbums(feed.recentlyAdded, in: .recentlyAdded, number: 0, to: &snapshot)
        if let memory = feed.onThisDay { appendAlbums([memory.album], in: .onThisDay, number: 1, to: &snapshot) }
        if !model.home.artists.isEmpty {
            snapshot.appendSections([.artists])
            snapshot.appendItems(model.home.artists.map(Item.artist))
        }
        appendAlbums(model.home.rediscover, in: .rediscover, number: 2, to: &snapshot)
        let isFirst = data?.snapshot().numberOfItems == 0
        let known = Set(data?.snapshot().itemIdentifiers ?? [])
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { known.contains($0) })
        data?.apply(snapshot, animatingDifferences: !isFirst)
        lightFirst()
        guard isFirst else { return }
        showStatus()
        (tabBarController as? TVTabController)?.focusOnPage()
    }

    private func appendAlbums(
        _ list: [Album], in section: Section, number: Int, to snapshot: inout NSDiffableDataSourceSnapshot<Section, Item>
    ) {
        guard !list.isEmpty else { return }
        snapshot.appendSections([section])
        for album in list where albums["\(number)\(album.id)"] == nil {
            albums["\(number)\(album.id)"] = album
            snapshot.appendItems([.album(section: number, album.id)])
        }
    }

    /// The screen takes the hero's colours before the focus has moved anywhere.
    private func lightFirst() {
        guard !hasLit, let cover = heroContent()?.cover.lead else { return }
        hasLit = true
        TVRouter.shared.light(cover)
    }

    private func title(of section: Section) -> String {
        switch section {
        case .notice, .hero: ""
        case .jumpBackIn: HomeCopy.title(for: .jumpBackIn)
        case .madeForYou: HomeCopy.title(for: .madeForYou)
        case .recentlyAdded: HomeCopy.title(for: .recentlyAdded)
        case .artists: String(localized: "Artists")
        case .rediscover: String(localized: "Rediscover")
        case .onThisDay: model.home.feed.onThisDay.map { HomeCopy.onThisDayHeadline($0.pick) } ?? HomeCopy.title(for: .onThisDay)
        }
    }

    private func cell(in view: UICollectionView, at index: IndexPath, for item: Item) -> UICollectionViewCell? {
        switch item {
        case .notice:
            let cell = view.dequeueReusableCell(withReuseIdentifier: TVOptionCell.reuseID, for: index)
            if let notice { (cell as? TVOptionCell)?.show(notice.content) }
            return cell
        case .hero:
            let cell = view.dequeueReusableCell(withReuseIdentifier: TVHomeHeroCell.reuseID, for: index)
            if let content = heroContent() { (cell as? TVHomeHeroCell)?.show(content) }
            return cell
        case .back, .mix, .radio, .album, .artist:
            let cell = view.dequeueReusableCell(withReuseIdentifier: TVPosterCell.reuseID, for: index)
            if let content = poster(for: item) { (cell as? TVPosterCell)?.show(content) }
            return cell
        }
    }

    private func poster(for item: Item) -> TVPosterCell.Content? {
        let home = model.home
        switch item {
        case .notice, .hero:
            return nil
        case .back(let context):
            guard let entry = home.feed.jumpBackIn.first(where: { $0.context == context }) else { return nil }
            return .init(cover: Self.cover(of: entry), title: context.title, subtitle: context.subtitle)
        case .mix(let id):
            guard let mix = home.feed.mixes.first(where: { $0.id == id }) else { return nil }
            return .init(cover: .mosaic(id: "mix:\(id)", (home.mixCovers[id] ?? []).map(TVCover.Key.init)), title: mix.title, subtitle: mix.subtitle)
        case .radio:
            return .init(
                cover: .symbol("dot.radiowaves.left.and.right", seed: "library-radio"), title: HomeCopy.libraryRadio,
                subtitle: HomeCopy.libraryRadioSubtitle
            )
        case .album(let section, let id):
            guard let album = albums["\(section)\(id)"] else { return nil }
            let detail = section == 1 ? home.feed.onThisDay.map { HomeCopy.onThisDayDetail($0.pick) } : album.artist
            return .init(cover: .album(album), title: album.title, subtitle: detail)
        case .artist(let artist):
            return .init(cover: artist.cover, title: artist.name, subtitle: String(localized: "\(artist.albums) albums"), isRound: true)
        }
    }

    private static func cover(of item: HomeFeed.Item) -> TVCover {
        if item.context.kind == .album, let album = item.coverAlbums.first { return .album(album) }
        return .mosaic(id: item.context.key, item.coverAlbums.map(TVCover.Key.init))
    }

    override func cover(at index: IndexPath) -> TVCover? {
        guard let item = data?.itemIdentifier(for: index) else { return nil }
        return poster(for: item)?.cover
    }

    private func heroContent() -> TVHomeHeroCell.Content? {
        let feed = model.home.feed
        switch feed.hero {
        case .resume: return feed.resume.map(resumeContent)
        case .upNext: return feed.upNext.map(mixContent)
        case .dayOne: return feed.dayOne.map(dayOneContent)
        case .empty: return nil
        }
    }

    private func resumeContent(_ resume: HomeFeed.Resume) -> TVHomeHeroCell.Content {
        let track = resume.currentTrack
        let context = resume.context
        var actions: [TVStatusView.Action] = [.init(title: HomeCopy.resume, symbol: "play.fill") { TVPlay.resume() }]
        if let album = resume.album, context.kind == .album {
            actions.append(.init(title: HomeCopy.goToAlbum, symbol: "square.stack") { TVRouter.shared.open(album) })
        } else if context.kind == .playlist, let id = Int64(context.id) {
            actions.append(.init(title: HomeCopy.goToPlaylist, symbol: "music.note.list") {
                TVRouter.shared.open(.playlist(id: id, name: context.title))
            })
        }
        actions.append(.init(title: HomeCopy.shuffleLibrary, symbol: "shuffle") { TVPlay.shuffleLibrary() })
        return .init(
            cover: resume.album.map(TVCover.album) ?? .album(.init(title: track.albumTitle, artist: track.credit)),
            kicker: HomeCopy.resumeKicker(ResumeRecency.of(resume.point.savedAt, now: Date(), calendar: .current)), title: context.kind == .queue ? track.title : context.title,
            subtitle: context.kind == .queue ? track.artist : HomeCopy.trackLine(index: resume.point.trackIndex + 1, title: track.title),
            detail: [context.kind == .queue ? track.albumTitle : track.artist, HomeCopy.remaining(resume.point.remainingSeconds)]
                .filter { !$0.isEmpty }.joinedByDots(),
            progress: Self.share(of: resume.point), actions: actions
        )
    }

    private static func share(of point: ResumePoint) -> Double? {
        let all = point.durations.reduce(0, +)
        return all > 0 ? min(max(1 - point.remainingSeconds / all, 0), 1) : nil
    }

    private func mixContent(_ next: HomeFeed.UpNext) -> TVHomeHeroCell.Content {
        let mix = next.mix
        return .init(
            cover: .mosaic(id: "mix:\(mix.id)", next.albums.map(TVCover.Key.init)),
            kicker: HomeCopy.upNextKicker(isPlaying: AudioPlayer.shared.isPlaying), title: mix.title, subtitle: mix.subtitle,
            detail: HomeCopy.mixMeta(count: mix.tracks.count, seconds: mix.tracks.reduce(0) { $0 + $1.duration }),
            actions: [
                .init(title: HomeCopy.play, symbol: "play.fill") { TVPlay.mix(mix) },
                .init(title: HomeCopy.shuffle, symbol: "shuffle") { TVPlay.mix(mix, shuffled: true) },
                .init(title: HomeCopy.shuffleLibrary, symbol: "music.note.house") { TVPlay.shuffleLibrary() },
            ]
        )
    }

    private func dayOneContent(_ day: HomeFeed.DayOne) -> TVHomeHeroCell.Content {
        .init(
            cover: .mosaic(id: "day-one", day.coverAlbums.map(TVCover.Key.init)), kicker: HomeCopy.dayOneKicker,
            title: HomeCopy.dayOneTitle, subtitle: HomeCopy.dayOneCounts(songs: day.songs, albums: day.albums),
            detail: day.hiRes > 0 ? HomeCopy.hiResCount(day.hiRes) : nil,
            actions: [
                .init(title: HomeCopy.shuffleLibrary, symbol: "shuffle") { TVPlay.shuffleLibrary() },
                .init(title: HomeCopy.libraryRadio, symbol: "dot.radiowaves.left.and.right") { TVPlay.libraryRadio() },
            ]
        )
    }

    override func collectionView(
        _ collectionView: UICollectionView, didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
        with coordinator: UIFocusAnimationCoordinator
    ) {
        super.collectionView(collectionView, didUpdateFocusIn: context, with: coordinator)
        hasHadFocus = true
        guard context.nextFocusedIndexPath == nil, context.nextFocusedItem is TVButton, let cover = heroContent()?.cover else { return }
        TVFocusLight.shared.rest(on: cover)
    }

    override func mayFocus(at index: IndexPath) -> Bool {
        data?.itemIdentifier(for: index) != .hero
    }

    override func menu(at index: IndexPath) -> UIMenu? {
        switch data?.itemIdentifier(for: index) {
        case .album(let section, let id): albums["\(section)\(id)"].map { TVTrackMenu.menu(for: $0) }
        case .artist(let artist): TVTrackMenu.menu(forArtist: artist.name)
        case .notice: notice?.menu?()
        case .hero, .back, .mix, .radio, nil: nil
        }
    }

    override func open(at index: IndexPath) {
        let feed = model.home.feed
        switch data?.itemIdentifier(for: index) {
        case .notice: notice?.run()
        case .back(let context):
            guard let entry = feed.jumpBackIn.first(where: { $0.context == context }) else { return }
            TVPlay.context(entry, mixes: feed.mixes)
        case .mix(let id):
            guard let mix = feed.mixes.first(where: { $0.id == id }) else { return }
            TVRouter.shared.open(.mix(mix))
        case .radio: TVPlay.libraryRadio()
        case .album(let section, let id):
            guard let album = albums["\(section)\(id)"] else { return }
            TVRouter.shared.open(album)
        case .artist(let artist): TVRouter.shared.openArtist(artist.name)
        case .hero, nil: break
        }
    }
}
