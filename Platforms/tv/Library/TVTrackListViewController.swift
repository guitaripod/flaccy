import FlaccyCore
import FlaccyEngine
import UIKit

/// An album, a playlist, a mix or the loved songs: its cover and buttons on the left, its songs on the right.
final class TVTrackListViewController: TVLibraryPage {

    private nonisolated struct Row: Hashable, Sendable {
        let index: Int
        let path: String
    }

    private static let coverSide: CGFloat = 460
    private let source: TVTrackListSource
    private var page = TVTrackListSource.Page()
    private var hasRead = false
    private var working: Task<Void, Never>?
    private var data: UICollectionViewDiffableDataSource<Int, Row>?

    private let cover = TVCoverView(side: TVTrackListViewController.coverSide, corner: 20, liftsOnFocus: false)
    private let titleLabel = UILabel.tv(font: TVFont.title, lines: 2)
    private let artistLabel = UILabel.tv(font: TVFont.body, color: TVColor.secondInk, lines: 2)
    private let detailLabel = UILabel.tv(font: TVFont.caption, color: TVColor.secondInk, lines: 2)
    private lazy var playButton = TVButton(HomeCopy.play, symbol: "play.fill", style: .prominent) { [weak self] in self?.play() }
    private lazy var shuffleButton: TVButton = {
        let button = TVButton(nil, symbol: "shuffle", style: .round(76)) { [weak self] in self?.play(shuffled: true) }
        button.accessibilityLabel = HomeCopy.shuffle
        return button
    }()
    private lazy var artistButton = TVButton(String(localized: "Go to Artist"), symbol: "music.microphone") { [weak self] in
        guard case .album(let album)? = self?.source else { return }
        TVRouter.shared.openArtist(album.artist)
    }
    private let betweenSides = UIFocusGuide()

    init(source: TVTrackListSource) {
        self.source = source
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var sources: [Notification.Name] {
        [
            AudioPlayer.trackDidChange, AudioPlayer.playbackStateDidChange, LovedTracksService.didChange, SmartPlaylistLibrary.didChange,
            ServerSyncLifecycle.changesDidArrive, RemoteAvailability.didChange,
        ]
    }

    override func makeLayout() -> UICollectionViewLayout {
        TVLayout.page { [weak self] section, _ in
            let rows = TVLayout.rows(height: TVMetrics.trackRowHeight, spacing: 6, inset: 40)
            guard let self, !self.page.discs.isEmpty else { return rows }
            rows.boundarySupplementaryItems = [TVLayout.header()]
            rows.contentInsets.bottom = section == self.page.discs.count - 1 ? TVMetrics.sectionSpacing : 20
            return rows
        }
    }

    override func viewDidLoad() {
        makeData()
        super.viewDidLoad()
        makeSide()
        fillSide()
    }

    override var lead: TVCover.Key? {
        if case .album(let album) = source { return TVCover.Key(album) }
        return source.cover(page).lead
    }

    /// The gap between the buttons and the songs leads to whichever side the focus is not on.
    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let isAmongSongs = context.nextFocusedView?.isDescendant(of: collection) ?? false
        betweenSides.preferredFocusEnvironments = isAmongSongs ? [playButton] : [collection]
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        page.tracks.isEmpty ? super.preferredFocusEnvironments : [playButton]
    }

    private func makeSide() {
        cover.layer.shadowColor = UIColor.black.cgColor
        cover.layer.shadowOpacity = 0.45
        cover.layer.shadowRadius = 40
        cover.layer.shadowOffset = CGSize(width: 0, height: 24)
        let buttons = UIStackView.tv(.horizontal, spacing: 28, alignment: .center, [playButton, shuffleButton])
        let side = UIStackView.tv(.vertical, spacing: 8, alignment: .leading, [cover, titleLabel, artistLabel, detailLabel, buttons, artistButton])
        side.setCustomSpacing(34, after: cover)
        side.setCustomSpacing(28, after: detailLabel)
        side.setCustomSpacing(24, after: buttons)
        artistButton.isHidden = !source.isAlbum
        artistButton.fit(Self.coverSide)
        view.add(side)
        view.addLayoutGuide(betweenSides)
        betweenSides.preferredFocusEnvironments = [collection]
        collection.superview?.constraints.filter { $0.firstItem === collection && $0.firstAttribute == .leading }.forEach { $0.isActive = false }
        collection.clipsToBounds = true
        NSLayoutConstraint.activate([
            side.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: TVMetrics.side),
            side.widthAnchor.constraint(equalToConstant: Self.coverSide),
            side.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            collection.leadingAnchor.constraint(equalTo: side.trailingAnchor, constant: 60),
            betweenSides.leadingAnchor.constraint(equalTo: side.trailingAnchor),
            betweenSides.trailingAnchor.constraint(equalTo: collection.leadingAnchor),
            betweenSides.topAnchor.constraint(equalTo: view.topAnchor),
            betweenSides.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func makeData() {
        collection.register(TVTrackCell.self, forCellWithReuseIdentifier: TVTrackCell.reuseID)
        collection.register(TVHeaderView.self, forSupplementaryViewOfKind: TVHeaderView.kind, withReuseIdentifier: TVHeaderView.reuseID)
        let data = UICollectionViewDiffableDataSource<Int, Row>(collectionView: collection) { [weak self] view, index, row in
            let cell = view.dequeueReusableCell(withReuseIdentifier: TVTrackCell.reuseID, for: index)
            if let content = self?.content(of: row) { (cell as? TVTrackCell)?.show(content) }
            return cell
        }
        data.supplementaryViewProvider = { [weak self] view, kind, index in
            let header = view.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: TVHeaderView.reuseID, for: index)
            if let discs = self?.page.discs, discs.indices.contains(index.section) { (header as? TVHeaderView)?.show(discs[index.section].name) }
            return header
        }
        self.data = data
    }

    private func content(of row: Row) -> TVTrackCell.Content? {
        guard page.tracks.indices.contains(row.index) else { return nil }
        let track = page.tracks[row.index]
        guard case .album(let album) = source else {
            return .init(
                track, cover: .album(.init(title: track.albumTitle, artist: track.credit)),
                subtitle: [track.artist, track.albumTitle].filter { !$0.isEmpty }.joinedByDots()
            )
        }
        let place = track.trackNumber > 0 ? track.trackNumber : row.index + 1
        return .init(track, number: place.formatted(), subtitle: track.artist == album.artist ? nil : track.artist)
    }

    override func refresh() {
        working?.cancel()
        working = Task { [weak self, source] in
            let page = await source.read(albums: Library.shared.albums, library: Library.shared.allTracks)
            guard !Task.isCancelled else { return }
            self?.show(page)
        }
    }

    private func show(_ page: TVTrackListSource.Page) {
        let isFirst = !hasRead
        hasRead = true
        self.page = page
        var snapshot = NSDiffableDataSourceSnapshot<Int, Row>()
        let rows = page.tracks.enumerated().map { Row(index: $0.offset, path: $0.element.fileURL.absoluteString) }
        if page.discs.isEmpty {
            snapshot.appendSections([0])
            snapshot.appendItems(rows)
        } else {
            var start = 0
            for (number, disc) in page.discs.enumerated() {
                snapshot.appendSections([number])
                snapshot.appendItems(Array(rows[start..<(start + disc.tracks.count)]), toSection: number)
                start += disc.tracks.count
            }
        }
        let known = Set(data?.snapshot().itemIdentifiers ?? [])
        snapshot.reconfigureItems(rows.filter { known.contains($0) })
        data?.apply(snapshot, animatingDifferences: false)
        fillSide()
        showStatus()
        guard isFirst else { return }
        TVRouter.shared.light(lead)
        setNeedsFocusUpdate()
    }

    private func fillSide() {
        cover.show(source.cover(page), crossfades: true)
        titleLabel.text = source.title
        switch source {
        case .album(let album):
            artistLabel.text = album.artist
            detailLabel.text = [album.year.map { String($0.prefix(4)) }, album.genre, DetailChip.albumQualitySummary(tracks: album.tracks)]
                .compactMap { $0 }.filter { !$0.isEmpty }.joinedByDots()
        case .mix(let mix): artistLabel.text = mix.subtitle
        case .playlist, .smart, .loved: artistLabel.text = nil
        }
        artistLabel.isHidden = artistLabel.text?.isEmpty ?? true
        if hasRead, !page.tracks.isEmpty {
            let summary = PlaylistCopy.summary(songs: page.tracks.count, seconds: page.tracks.reduce(0) { $0 + $1.duration }, missing: 0)
            detailLabel.text = [source.isAlbum ? detailLabel.text : nil, summary].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
        }
        detailLabel.isHidden = detailLabel.text?.isEmpty ?? true
        let isEmpty = page.tracks.isEmpty
        playButton.isEnabled = !isEmpty
        shuffleButton.isEnabled = !isEmpty
    }

    override var emptyWords: TVLibraryState.Words? {
        guard hasRead, page.tracks.isEmpty else { return nil }
        let back = TVStatusView.Action(title: String(localized: "Back"), symbol: "chevron.backward") { [weak self] in
            self?.navigationController?.popViewController(animated: true)
        }
        if page.isGone {
            return .init(
                symbol: "questionmark.folder", title: String(localized: "\(source.title) is gone"),
                body: String(localized: "It was removed from your library."), actions: [back]
            )
        }
        return .init(
            symbol: "music.note.list", title: String(localized: "No songs in \(source.title) yet"),
            body: String(localized: "Add songs to it on your iPhone, iPad, Mac or Linux computer and they show up here."), actions: [back]
        )
    }

    override func showStatus() {
        super.showStatus()
        let isBare = collection.isHidden
        for view in [cover, titleLabel, artistLabel, detailLabel, playButton, shuffleButton, artistButton] { view.alpha = isBare ? 0 : 1 }
        betweenSides.isEnabled = !isBare
    }

    private func play(at index: Int = 0, shuffled: Bool = false) {
        TVPlay.start(page.tracks, at: index, context: source.context, shuffled: shuffled)
    }

    override func open(at index: IndexPath) {
        guard let row = data?.itemIdentifier(for: index), page.tracks.indices.contains(row.index) else { return }
        if AudioPlayer.shared.currentTrack?.fileURL == page.tracks[row.index].fileURL {
            if !AudioPlayer.shared.isPlaying { TVPlay.resume() } else { TVRouter.shared.openPlayer() }
            return
        }
        play(at: row.index)
    }

    override func menu(at index: IndexPath) -> UIMenu? {
        guard let row = data?.itemIdentifier(for: index), page.tracks.indices.contains(row.index) else { return nil }
        return TVTrackMenu.menu(for: page.tracks[row.index], leavesOutAlbum: source.isAlbum)
    }
}
