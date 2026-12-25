import FlaccyCore
import UIKit

nonisolated enum ArtistPageSection: Hashable, Sendable {
    case hero
    case actions
    case songs
    case featured
    case listening
    case discography
    case appearsOn
    case lacking
    case rail(Int)
    case similar
    case story
    case facts
    case links
    case footer
}

nonisolated enum ArtistPageFeature: Hashable, Sendable {
    case latest
    case favourite
}

nonisolated enum ArtistPageItem: Hashable, Sendable {
    case hero
    case actions
    case song(URL)
    case feature(ArtistPageFeature)
    case listening
    case release(String)
    case appearance(String)
    case lacking
    case member(rail: Int, mbid: String)
    case similar(String)
    case story
    case fact(ArtistPageCopy.Fact)
    case link(ArtistLinkKind)
    case footer

    /// Items drawn in the page's accent, redrawn when the photo's colours replace the sleeve's.
    var followsAccent: Bool {
        switch self {
        case .hero, .feature, .listening: true
        default: false
        }
    }

    /// Items whose words change in place as answers land, redrawn on every snapshot.
    var changesInPlace: Bool {
        switch self {
        case .hero, .actions, .listening, .lacking, .story, .footer, .song: true
        default: false
        }
    }
}

extension ArtistDetailViewController {

    static let sideInset: CGFloat = 20
    static let wideWidth: CGFloat = 700

    func setupCollectionView() {
        collectionView = FoldAwareCollectionView(frame: .zero, collectionViewLayout: createLayout())
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.delegate = self
        collectionView.backgroundColor = .clear
        collectionView.indicatorStyle = .white
        collectionView.contentInsetAdjustmentBehavior = .never
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    func createLayout() -> UICollectionViewCompositionalLayout {
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            guard let self, let section = self.dataSource?.sectionIdentifier(for: index) else { return nil }
            return self.layoutSection(section, environment: environment)
        }
        return layout
    }

    private var trailingInset: CGFloat {
        (collectionView as? FoldAwareCollectionView)?.leadingPageTrailingInset(leading: Self.sideInset, trailing: Self.sideInset) ?? Self.sideInset
    }

    private func layoutSection(_ section: ArtistPageSection, environment: any NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let width = environment.container.effectiveContentSize.width
        let wide = width >= Self.wideWidth
        let insets = NSDirectionalEdgeInsets(top: 0, leading: Self.sideInset, bottom: 28, trailing: trailingInset)
        switch section {
        case .hero:
            let height = ArtistHeroCell.height(for: view.bounds.size)
            let layoutSection = Self.list(height: .absolute(height), spacing: 0)
            layoutSection.contentInsetsReference = .none
            return layoutSection
        case .actions:
            let layoutSection = Self.list(height: .estimated(48), spacing: 0)
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: 18, leading: Self.sideInset, bottom: 28, trailing: trailingInset)
            return layoutSection
        case .songs:
            let layoutSection = Self.grid(columns: wide ? 2 : 1, height: .estimated(58), spacing: wide ? 24 : 0, rowSpacing: 0)
            layoutSection.contentInsets = insets
            layoutSection.boundarySupplementaryItems = [Self.header()]
            return layoutSection
        case .featured:
            let layoutSection = Self.grid(columns: width >= 560 ? 2 : 1, height: .estimated(120), spacing: 12, rowSpacing: 12)
            layoutSection.contentInsets = insets
            return layoutSection
        case .listening:
            let layoutSection = Self.list(height: .estimated(360), spacing: 0)
            layoutSection.contentInsets = insets
            return layoutSection
        case .discography, .appearsOn:
            let header = Self.header()
            if let grid = (collectionView as? FoldAwareCollectionView)?.foldGrid(
                leading: 16, trailing: 16, columnsForSide: AdaptiveLayout.shelfColumns(forWidth:)
            ) {
                let layoutSection = NSCollectionLayoutSection.foldGrid(
                    grid, spacing: 12, rowSpacing: 16, height: .estimated(240),
                    insets: NSDirectionalEdgeInsets(top: 4, leading: 16, bottom: 28, trailing: 16)
                )
                layoutSection.boundarySupplementaryItems = [header]
                return layoutSection
            }
            let layoutSection = Self.grid(columns: AdaptiveLayout.shelfColumns(forWidth: width), height: .estimated(240), spacing: 12, rowSpacing: 16)
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 16, bottom: 28, trailing: 16)
            layoutSection.boundarySupplementaryItems = [header]
            return layoutSection
        case .lacking:
            let layoutSection = Self.list(height: .absolute(lackingSize.height), spacing: 0)
            layoutSection.contentInsets.bottom = 28
            return layoutSection
        case .rail, .similar:
            let size = NSCollectionLayoutSize(widthDimension: .absolute(ArtistPortraitCell.side + 16), heightDimension: .estimated(196))
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
            let layoutSection = NSCollectionLayoutSection(group: group)
            layoutSection.orthogonalScrollingBehavior = .continuous
            layoutSection.interGroupSpacing = 8
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: Self.sideInset - 8, bottom: 24, trailing: Self.sideInset)
            layoutSection.boundarySupplementaryItems = [Self.header(leading: 8)]
            return layoutSection
        case .story:
            let layoutSection = Self.list(height: .estimated(160), spacing: 0)
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: Self.sideInset, bottom: 18, trailing: trailingInset)
            layoutSection.boundarySupplementaryItems = [Self.header()]
            return layoutSection
        case .facts:
            let columns = width >= 900 ? 4 : (wide ? 3 : 2)
            let layoutSection = Self.grid(columns: columns, height: .estimated(56), spacing: 16, rowSpacing: 8)
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: Self.sideInset, bottom: 18, trailing: trailingInset)
            if showsAboutHeader(on: .facts) { layoutSection.boundarySupplementaryItems = [Self.header()] }
            return layoutSection
        case .links:
            let size = NSCollectionLayoutSize(widthDimension: .estimated(120), heightDimension: .estimated(38))
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
            let layoutSection = NSCollectionLayoutSection(group: group)
            layoutSection.orthogonalScrollingBehavior = .continuous
            layoutSection.interGroupSpacing = 8
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: Self.sideInset, bottom: 18, trailing: Self.sideInset)
            return layoutSection
        case .footer:
            let layoutSection = Self.list(height: .estimated(40), spacing: 0)
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Self.sideInset, bottom: 12, trailing: trailingInset)
            return layoutSection
        }
    }

    private static func list(height: NSCollectionLayoutDimension, spacing: CGFloat) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: height)
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = spacing
        return section
    }

    private static func grid(columns: Int, height: NSCollectionLayoutDimension, spacing: CGFloat, rowSpacing: CGFloat) -> NSCollectionLayoutSection {
        let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1 / CGFloat(columns)), heightDimension: height))
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: height),
            repeatingSubitem: item,
            count: columns
        )
        group.interItemSpacing = .fixed(spacing)
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = rowSpacing
        return section
    }

    private static func header(leading: CGFloat = 0) -> NSCollectionLayoutBoundarySupplementaryItem {
        let item = NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(44)),
            elementKind: ArtistSectionHeaderView.kind,
            alignment: .top
        )
        item.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: leading, bottom: 0, trailing: 0)
        return item
    }

    /// The About heading sits over the story, or over the facts when there is no story.
    func showsAboutHeader(on section: ArtistPageSection) -> Bool {
        section == .story || (section == .facts && storyText == nil)
    }

    func configureDataSource() {
        let hero = UICollectionView.CellRegistration<ArtistHeroCell, ArtistPageItem> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.configure(with: self.heroContent)
            cell.onPhotoTap = { [weak self] in self?.showPhoto() }
            cell.follow(offset: self.collectionView.contentOffset.y)
        }
        let actions = UICollectionView.CellRegistration<ArtistActionsCell, ArtistPageItem> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.onPlay = { [weak self] in self?.playAll(shuffled: false) }
            cell.onShuffle = { [weak self] in self?.playAll(shuffled: true) }
            cell.onStation = { [weak self] in self?.startStation() }
            cell.configure(playable: !self.library.owned.isEmpty, menu: self.moreMenu())
        }
        let song = UICollectionView.CellRegistration<ArtistSongCell, ArtistPageItem> { [weak self] cell, indexPath, item in
            guard let self, case .song(let url) = item, let entry = self.currentSongs.first(where: { $0.track.fileURL == url }) else { return }
            let sleeve = self.sleeve(of: entry.track)
            cell.configure(track: entry.track, rank: indexPath.item + 1, plays: entry.plays, sleeve: sleeve)
        }
        let feature = UICollectionView.CellRegistration<ArtistFeatureCell, ArtistPageItem> { [weak self] cell, _, item in
            guard let self, case .feature(let which) = item else { return }
            switch which {
            case .latest:
                guard let album = self.library.latest else { return }
                cell.configure(album: album, eyebrow: String(localized: "Latest Release"), detail: self.latestDetail(album), accent: self.accent)
            case .favourite:
                guard let album = self.library.favourite else { return }
                cell.configure(album: album, eyebrow: String(localized: "Your Most Played"), detail: self.favouriteDetail(album), accent: self.accent)
            }
        }
        let listeningCell = UICollectionView.CellRegistration<ArtistListeningCell, ArtistPageItem> { [weak self] cell, _, _ in
            guard let self, let listening = self.listening else { return }
            let facts = listening.facts(owned: self.library.ownedLengths)
            cell.configure(artist: self.artistName, facts: facts, listening: listening, unheard: self.library.unheard(listening).count, accent: self.accent)
            cell.onPlayUnheard = { [weak self] in self?.playUnheard() }
        }
        let release = UICollectionView.CellRegistration<AlbumCell, ArtistPageItem> { [weak self] cell, _, item in
            guard let self else { return }
            switch item {
            case .release(let id):
                guard let album = self.albums.first(where: { $0.id == id }) else { return }
                cell.configure(with: album, meta: ArtistPageCopy.releaseSubtitle(album, kind: self.library.kind(of: album)))
            case .appearance(let id):
                guard let album = self.appearsOn.first(where: { $0.id == id }) else { return }
                cell.configure(with: album)
            default: break
            }
        }
        let lackingShelf = UICollectionView.CellRegistration<DiscoverShelfCell, ArtistPageItem> { [weak self] cell, _, _ in
            guard let self, let content = self.lackingContent else { return }
            cell.shelf.delegate = self.discover
            cell.shelf.show(content)
        }
        let portrait = UICollectionView.CellRegistration<ArtistPortraitCell, ArtistPageItem> { [weak self] cell, _, item in
            guard let self else { return }
            switch item {
            case .member(let rail, let mbid):
                guard let member = self.rail(at: rail)?.members.first(where: { $0.mbid == mbid }) else { return }
                let photo: ArtistPortraitCell.Photo = self.portraits[member.mbid.lowercased()].map { .commons($0) } ?? .initials
                cell.configure(name: member.name, detail: ArtistPageCopy.roles(member), years: ArtistPageCopy.years(member), photo: photo)
            case .similar(let name):
                cell.configure(name: name, detail: self.similarDetail(name), years: nil)
            default: break
            }
        }
        let story = UICollectionView.CellRegistration<ArtistStoryCell, ArtistPageItem> { [weak self] cell, _, _ in
            guard let self, let text = self.storyText else { return }
            cell.configure(text: text, expanded: self.storyExpanded, links: self.storyLinks)
            cell.onToggle = { [weak self] in self?.toggleStory() }
            cell.onLink = { [weak self] url in self?.open(url) }
        }
        let fact = UICollectionView.CellRegistration<ArtistFactCell, ArtistPageItem> { cell, _, item in
            guard case .fact(let fact) = item else { return }
            cell.configure(fact)
        }
        let link = UICollectionView.CellRegistration<ArtistLinkCell, ArtistPageItem> { cell, _, item in
            guard case .link(let kind) = item else { return }
            cell.configure(kind: kind)
        }
        let footer = UICollectionView.CellRegistration<ArtistFooterCell, ArtistPageItem> { [weak self] cell, _, _ in
            cell.configure(self?.sources)
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .hero: collectionView.dequeueConfiguredReusableCell(using: hero, for: indexPath, item: item)
            case .actions: collectionView.dequeueConfiguredReusableCell(using: actions, for: indexPath, item: item)
            case .song: collectionView.dequeueConfiguredReusableCell(using: song, for: indexPath, item: item)
            case .feature: collectionView.dequeueConfiguredReusableCell(using: feature, for: indexPath, item: item)
            case .listening: collectionView.dequeueConfiguredReusableCell(using: listeningCell, for: indexPath, item: item)
            case .release, .appearance: collectionView.dequeueConfiguredReusableCell(using: release, for: indexPath, item: item)
            case .lacking: collectionView.dequeueConfiguredReusableCell(using: lackingShelf, for: indexPath, item: item)
            case .member, .similar: collectionView.dequeueConfiguredReusableCell(using: portrait, for: indexPath, item: item)
            case .story: collectionView.dequeueConfiguredReusableCell(using: story, for: indexPath, item: item)
            case .fact: collectionView.dequeueConfiguredReusableCell(using: fact, for: indexPath, item: item)
            case .link: collectionView.dequeueConfiguredReusableCell(using: link, for: indexPath, item: item)
            case .footer: collectionView.dequeueConfiguredReusableCell(using: footer, for: indexPath, item: item)
            }
        }

        let header = UICollectionView.SupplementaryRegistration<ArtistSectionHeaderView>(elementKind: ArtistSectionHeaderView.kind) { [weak self] view, _, indexPath in
            self?.configureHeader(view, at: indexPath)
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    func configureHeader(_ view: ArtistSectionHeaderView, at indexPath: IndexPath) {
        guard let section = dataSource.sectionIdentifier(for: indexPath.section) else { return }
        switch section {
        case .songs:
            view.configure(
                title: songs.title,
                chips: songs.showsChips ? [String(localized: "Popular"), String(localized: "Your Top")] : [],
                selected: songs.pick == .mine ? 1 : 0,
                accent: accent,
                onChip: { [weak self] index in self?.choose(index == 1 ? .mine : .popular) },
                trailing: songs.moreTitle(count: currentSongs.count),
                onTrailing: { [weak self] in self?.toggleSongs() }
            )
        case .discography:
            let shelves = library.shelves
            view.configure(
                title: String(localized: "Discography"),
                chips: shelves.map(ArtistPageCopy.shelf),
                selected: shelves.firstIndex(of: shelf) ?? 0,
                accent: accent,
                onChip: { [weak self] index in self?.choose(shelf: shelves[index]) }
            )
        case .appearsOn:
            view.configure(title: String(localized: "Appears On"))
        case .rail(let index):
            view.configure(title: rail(at: index)?.title ?? "")
        case .similar:
            view.configure(title: String(localized: "Fans Also Like"))
        case .story, .facts:
            view.configure(title: String(localized: "About"))
        default:
            view.configure(title: "")
        }
    }

    /// Redraws the headers on screen, whose chips and counts follow the page's state.
    func refreshHeaders() {
        for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: ArtistSectionHeaderView.kind) {
            guard let view = collectionView.supplementaryView(forElementKind: ArtistSectionHeaderView.kind, at: indexPath) as? ArtistSectionHeaderView else { continue }
            configureHeader(view, at: indexPath)
        }
    }

    func applySnapshot(animated: Bool = false) {
        guard let dataSource else { return }
        let before = Set(dataSource.snapshot().itemIdentifiers)
        var snapshot = NSDiffableDataSourceSnapshot<ArtistPageSection, ArtistPageItem>()
        func add(_ section: ArtistPageSection, _ items: [ArtistPageItem]) {
            guard !items.isEmpty else { return }
            snapshot.appendSections([section])
            snapshot.appendItems(items, toSection: section)
        }
        add(.hero, [.hero])
        add(.actions, [.actions])
        if songs.answered {
            add(.songs, currentSongs.prefix(songs.expanded ? ArtistSongsState.expandedCount : ArtistSongsState.shown).map { .song($0.track.fileURL) })
        }
        add(.featured, [library.latest.map { _ in .feature(.latest) }, library.favourite.map { _ in .feature(.favourite) }].compactMap { $0 })
        if let listening, listening.plays > 0 { add(.listening, [.listening]) }
        add(.discography, albums.filter { shelf.holds(library.kind(of: $0)) }.map { .release($0.id) })
        add(.appearsOn, appearsOn.map { .appearance($0.id) })
        if lackingContent != nil { add(.lacking, [.lacking]) }
        for (index, rail) in rails.enumerated() {
            add(.rail(index), rail.members.map { .member(rail: index, mbid: $0.mbid) })
        }
        add(.similar, similar.map { .similar($0) })
        if storyText != nil { add(.story, [.story]) }
        add(.facts, facts.map { .fact($0) })
        add(.links, (profile?.links ?? []).map { .link($0.kind) })
        if sources != nil { add(.footer, [.footer]) }
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { $0.changesInPlace && before.contains($0) })
        dataSource.apply(snapshot, animatingDifferences: animated && !UIAccessibility.isReduceMotionEnabled) { [weak self] in
            self?.refreshHeaders()
        }
    }

    func reconfigure(where predicate: (ArtistPageItem) -> Bool) {
        guard let dataSource else { return }
        var snapshot = dataSource.snapshot()
        let items = snapshot.itemIdentifiers.filter(predicate)
        guard !items.isEmpty else { return }
        snapshot.reconfigureItems(items)
        dataSource.apply(snapshot, animatingDifferences: false)
        refreshHeaders()
    }

    var heroContent: ArtistHeroContent {
        let sleeve = signatureAlbum.flatMap { album in
            album.artwork ?? AlbumArtworkCache.shared.artwork(forAlbum: album.title, artist: album.artist)
                ?? AlbumArtworkCache.shared.thumbnail(forAlbum: album.title, artist: album.artist)
        }
        if photo == nil, sleeve == nil || sleeve.map({ $0.size.width < 400 }) == true, let album = signatureAlbum {
            AlbumArtworkCache.shared.preloadArtwork(forAlbum: album.title, artist: album.artist)
        }
        return ArtistHeroContent(
            name: artistName,
            eyebrow: ArtistPageCopy.eyebrow(profile),
            lifeLine: ArtistPageCopy.lifeLine(profile),
            metaLine: ArtistPageCopy.metaLine(library),
            standing: ArtistPageCopy.standing(listening),
            photo: photo,
            sleeve: sleeve,
            accent: accent
        )
    }

    var rails: [(title: String, members: [ArtistMember])] {
        ArtistPageCopy.memberRails(profile)
    }

    /// How big the shelf of what the library lacks is, in line with the rest of the page.
    private var lackingSize: DiscoverShelfView.Size {
        let cover = DiscoverMetrics.coverElsewhere(traitCollection)
        let header = DiscoverShelfHeader.height(
            title: DiscoverCopy.notInYourLibrary, subtitle: lackingCount, hasButton: true, width: collectionView.bounds.width - 2 * Self.sideInset,
            traits: traitCollection
        )
        return DiscoverShelfView.Size(
            cover: cover, card: DiscoverCardView.height(side: cover, traits: traitCollection), header: header, leading: Self.sideInset, trailing: Self.sideInset
        )
    }

    private var lackingCount: String {
        DiscoverCopy.albums(lacking.shelf?.albums.count ?? 0)
    }

    /// The artist's records that the library does not have, `nil` when Discover knows of none.
    private var lackingContent: DiscoverShelfView.Content? {
        lacking.shelf.flatMap { shelf in
            shelf.albums.isEmpty ? nil : DiscoverShelfView.Content(
                title: DiscoverCopy.notInYourLibrary, subtitle: lackingCount,
                cards: shelf.albums.prefix(Discover.Page.onShelf).map { Discover.Card(album: $0) }, doors: [], kind: nil, wall: .artist(shelf.artist),
                world: shelf.world, person: shelf.person, day: shelf.day, size: lackingSize
            )
        }
    }

    func rail(at index: Int) -> (title: String, members: [ArtistMember])? {
        let rails = rails
        return rails.indices.contains(index) ? rails[index] : nil
    }

    var storyText: String? {
        record?.story?.text ?? lastFMBio
    }

    /// The page the story opens: Grokipedia's, else the Wikipedia article, else the artist's Last.fm page.
    var storyLinks: [ArtistStoryLink] {
        ArtistStoryLink.links(story: record?.story, lastFMBio: lastFMBio != nil, artist: artistName)
    }

    var facts: [ArtistPageCopy.Fact] {
        let genres = (profile?.genres).flatMap { $0.isEmpty ? nil : $0 } ?? Array(tags.prefix(ArtistProfile.genreLimit))
        return ArtistPageCopy.facts(profile: profile, genres: genres, reach: reach)
    }

    var sources: DiscoverSources? {
        ArtistPageCopy.sources(
            profile: profile != nil,
            story: record?.story != nil,
            lastFM: reach != nil || (record?.story == nil && lastFMBio != nil),
            portraits: !portraits.isEmpty
        ).map { DiscoverSources.artist($0, article: record?.story.flatMap { URL(string: $0.url) }) }
    }

    /// The record a song's cover is cached under: its album's credit, which on a compilation is not the song's artist.
    func sleeve(of track: Track) -> (title: String, artist: String) {
        let album = (albums + appearsOn).first { $0.tracks.contains { $0.fileURL == track.fileURL } }
        return (album?.title ?? track.albumTitle, album?.artist ?? track.credit)
    }

    /// "2016 · Album · 12 songs".
    func latestDetail(_ album: Album) -> String {
        [ArtistPageCopy.releaseSubtitle(album, kind: library.kind(of: album)), ArtistPageCopy.songs(album.tracks.count)].joinedByDots()
    }

    /// "1,204 plays · 1991".
    func favouriteDetail(_ album: Album) -> String {
        let plays = ArtistPageCopy.plays(album.tracks.reduce(0) { $0 + max(0, $1.playCount) })
        guard let year = ArtistDiscography.year(of: album.year) else { return plays }
        return [plays, year.asYear()].joinedByDots()
    }

    /// "3 albums" for a similar artist the library holds.
    func similarDetail(_ name: String) -> String? {
        let key = ArtistNames.key(name)
        let count = Library.shared.albums.count { ArtistNames.key($0.artist) == key }
        guard count > 0 else { return nil }
        return count == 1 ? String(localized: "1 album") : String(localized: "\(count) albums")
    }
}
