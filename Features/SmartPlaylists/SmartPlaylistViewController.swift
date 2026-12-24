import FlaccyCore
import FlaccyEngine
import GRDB
import MidgarCore
import UIKit

/// A smart playlist's page on the iPhone and iPad: its cover, name and rules in words, Play and Shuffle, and the songs
/// the rules pick now. It follows the database, so a play, a love, an edit of its rules or a change to the library
/// lands on the page as it happens; deleting the playlist anywhere closes it.
final class SmartPlaylistViewController: UIViewController, UITableViewDelegate, SonglinkShareable {

    private nonisolated enum Section: Hashable, Sendable { case songs }

    let playlistID: Int64
    private(set) var name: String
    private var rules: SmartPlaylistRules?
    private var songs: SmartPlaylistSongs?
    private(set) var tracks: [Track] = []
    private var tableView: UITableView!
    private var dataSource: UITableViewDiffableDataSource<Section, URL>!
    private var tracksByURL: [URL: Track] = [:]
    private var songsToken: AnyDatabaseCancellable?
    private var recordsToken: AnyDatabaseCancellable?
    private var coverKeys: [String] = []
    private var coverGeneration = 0
    private var artworkObserver: ArtworkChangeObserver?
    private let mosaicView = StackedArtworkMosaicView()
    private lazy var mosaicSide = mosaicView.widthAnchor.constraint(equalToConstant: AdaptiveLayout.stackedCoverMinimumSide)
    private var restingRoom = RestingRoom()
    private let eyebrowLabel = UILabel()
    private let nameLabel = UILabel()
    private let rulesLabel = UILabel()
    private let sizeLabel = UILabel()
    private let buttonStack = ButtonRow([], spacing: 12)
    private let emptyLabel = UILabel()

    init(playlistID: Int64, name: String) {
        self.playlistID = playlistID
        self.name = name
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .flaccyBackground
        navigationItem.largeTitleDisplayMode = .never
        setupTable()
        setupHeader()
        updateBarItems()
        observe()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(playbackChanged), name: AudioPlayer.trackDidChange, object: nil)
        center.addObserver(self, selector: #selector(playbackChanged), name: AudioPlayer.playbackStateDidChange, object: nil)
        center.addObserver(self, selector: #selector(libraryChanged), name: Library.didUpdateNotification, object: nil)
        center.addObserver(self, selector: #selector(libraryChanged), name: Library.tracksRevised, object: nil)
        artworkObserver = ArtworkChangeObserver { [weak self] in self?.coverChanged($0) }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.view.setNeedsLayout()
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateBarTitle()
        guard let header = tableView.tableHeaderView else { return }
        mosaicSide.constant = AdaptiveLayout.stackedCoverSide(in: restingRoom.room(of: view))
        let size = header.systemLayoutSizeFitting(
            CGSize(width: tableView.bounds.width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        )
        guard header.frame.size.height != size.height else { return }
        header.frame.size.height = size.height
        tableView.tableHeaderView = header
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateBarTitle()
    }

    /// The navigation bar names the playlist once its big name has scrolled away.
    private func updateBarTitle() {
        navigationItem.setFittingTitle(name, visibility: titleVisibility(behind: nameLabel, in: tableView))
    }

    /// Follows the playlist's songs and its name and rules. A playlist deleted elsewhere closes its page.
    private func observe() {
        songsToken = DatabaseManager.shared.observeSmartPlaylistSongs(id: playlistID) { [weak self] songs in
            guard let self else { return }
            guard let songs else {
                self.vanished()
                return
            }
            self.songs = songs
            self.applySongs()
        }
        recordsToken = DatabaseManager.shared.observeSmartPlaylists { [weak self] records in
            guard let self, let record = records.first(where: { $0.id == self.playlistID }) else { return }
            self.name = record.name
            self.rules = record.decodedRules
            self.updateHeaderText()
        }
    }

    private func applySongs() {
        guard let songs else { return }
        tracks = SmartPlaylistLibrary.tracks(songs)
        tracksByURL = Dictionary(tracks.map { ($0.fileURL, $0) }, uniquingKeysWith: { first, _ in first })
        var snapshot = NSDiffableDataSourceSnapshot<Section, URL>()
        snapshot.appendSections([.songs])
        snapshot.appendItems(tracks.map(\.fileURL).uniqued())
        let previous = Set(dataSource.snapshot().itemIdentifiers)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter(previous.contains))
        dataSource.apply(snapshot, animatingDifferences: !previous.isEmpty && !UIAccessibility.isReduceMotionEnabled)
        emptyLabel.isHidden = !tracks.isEmpty
        updateHeaderText()
        updateCoverIfAlbumsChanged()
        MidgarLog.debug("Smart playlist \(playlistID) shows \(tracks.count) songs", category: .ui)
    }

    @objc private func libraryChanged() {
        applySongs()
    }

    @objc private func playbackChanged() {
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func vanished() {
        songsToken = nil
        recordsToken = nil
        guard let navigation = navigationController, navigation.viewControllers.contains(self),
              navigation.viewControllers.first !== self else { return }
        if navigation.topViewController === self {
            navigation.popViewController(animated: true)
        } else {
            navigation.viewControllers.removeAll { $0 === self }
        }
    }

    private func setupTable() {
        tableView = UITableView(frame: .zero, style: .plain)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.delegate = self
        tableView.separatorStyle = .none
        tableView.backgroundColor = .clear
        tableView.register(PlaylistTrackCell.self, forCellReuseIdentifier: PlaylistTrackCell.reuseID)
        tableView.accessibilityIdentifier = "smartPlaylist.songs"
        dataSource = UITableViewDiffableDataSource(tableView: tableView) { [weak self] tableView, indexPath, url in
            let cell = tableView.dequeueReusableCell(withIdentifier: PlaylistTrackCell.reuseID, for: indexPath) as! PlaylistTrackCell
            if let self, let track = self.tracksByURL[url] {
                let player = AudioPlayer.shared
                cell.configure(with: track, isCurrent: player.currentTrack?.fileURL == url, isPlaying: player.isPlaying)
            }
            return cell
        }
        dataSource.defaultRowAnimation = .fade
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func setupHeader() {
        mosaicView.translatesAutoresizingMaskIntoConstraints = false
        mosaicView.artworkLabel = String(localized: "Playlist artwork")

        eyebrowLabel.font = .preferredFont(forTextStyle: .footnote).withWeight(.semibold)
        eyebrowLabel.adjustsFontForContentSizeCategory = true
        eyebrowLabel.textColor = .tintColor
        eyebrowLabel.text = SmartPlaylistCopy.smartPlaylist.localizedUppercase
        let gear = UIImageView(image: UIImage(systemName: "gearshape.fill"))
        gear.tintColor = .tintColor
        gear.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote, scale: .small)
        let eyebrow = UIStackView(arrangedSubviews: [gear, eyebrowLabel])
        eyebrow.spacing = 4
        eyebrow.isAccessibilityElement = true
        eyebrow.accessibilityLabel = SmartPlaylistCopy.smartPlaylist

        nameLabel.font = UIFontMetrics(forTextStyle: .title1).scaledFont(for: .systemFont(ofSize: 26, weight: .bold))
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.numberOfLines = 2
        nameLabel.textAlignment = .center
        nameLabel.accessibilityTraits = .header
        nameLabel.accessibilityIdentifier = "smartPlaylist.name"

        for label in [rulesLabel, sizeLabel] {
            label.font = .preferredFont(forTextStyle: .subheadline)
            label.adjustsFontForContentSizeCategory = true
            label.textColor = .flaccySecondaryLabel
            label.numberOfLines = 0
            label.textAlignment = .center
        }
        rulesLabel.accessibilityIdentifier = "smartPlaylist.rules"
        sizeLabel.accessibilityIdentifier = "smartPlaylist.size"

        let info = UIStackView(arrangedSubviews: [eyebrow, nameLabel, rulesLabel, sizeLabel])
        info.axis = .vertical
        info.spacing = 4
        info.alignment = .center
        info.setCustomSpacing(6, after: eyebrow)

        let play = Self.headerButton(title: String(localized: "Play"), systemImage: "play.fill") { [weak self] in
            guard let self else { return }
            SmartPlaylistCommands.play(id: self.playlistID, shuffled: false, in: self.view)
        }
        play.accessibilityIdentifier = "smartPlaylist.play"
        let shuffle = Self.headerButton(title: String(localized: "Shuffle"), systemImage: "shuffle") { [weak self] in
            guard let self else { return }
            SmartPlaylistCommands.play(id: self.playlistID, shuffled: true, in: self.view)
        }
        for capsule in [GlassCapsule(hosting: play, height: 48), GlassCapsule(hosting: shuffle, height: 48)] {
            buttonStack.addArrangedSubview(capsule)
        }

        emptyLabel.text = SmartPlaylistCopy.noSongsMessage
        emptyLabel.font = .preferredFont(forTextStyle: .subheadline)
        emptyLabel.adjustsFontForContentSizeCategory = true
        emptyLabel.textColor = .flaccySecondaryLabel
        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        emptyLabel.isHidden = true

        let main = UIStackView(arrangedSubviews: [mosaicView, info, buttonStack, emptyLabel])
        main.axis = .vertical
        main.spacing = 16
        main.setCustomSpacing(20, after: info)
        main.alignment = .center
        main.translatesAutoresizingMaskIntoConstraints = false
        let header = UIView()
        header.addSubview(main)
        let guide = header.safeAreaLayoutGuide
        let column = main.widthAnchor.constraint(lessThanOrEqualToConstant: 560)
        let leading = main.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 24)
        let trailing = main.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -24)
        let bottom = main.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -16)
        for constraint in [leading, trailing, mosaicSide] { constraint.priority = .almostRequired }
        bottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            main.topAnchor.constraint(equalTo: header.topAnchor, constant: 20),
            main.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            column, leading, trailing, bottom, mosaicSide,
            info.widthAnchor.constraint(equalTo: main.widthAnchor),
            buttonStack.widthAnchor.constraint(equalTo: main.widthAnchor),
            emptyLabel.widthAnchor.constraint(equalTo: main.widthAnchor),
            mosaicView.heightAnchor.constraint(equalTo: mosaicView.widthAnchor),
        ])
        header.frame.size.width = view.bounds.width
        tableView.tableHeaderView = header
        updateHeaderText()
    }

    private func updateHeaderText() {
        nameLabel.text = name
        title = name
        updateBarTitle()
        rulesLabel.text = rules.map(SmartPlaylistCopy.summary)
        let seconds = tracks.reduce(0) { $0 + $1.duration }
        sizeLabel.text = songs == nil ? " " : SmartPlaylistCopy.size(songs: tracks.count, seconds: seconds)
        for case let capsule as GlassCapsule in buttonStack.arrangedSubviews {
            capsule.alpha = tracks.isEmpty ? 0.45 : 1
        }
        view.setNeedsLayout()
    }

    private func updateBarItems() {
        let edit = UIBarButtonItem(title: SmartPlaylistCopy.editRules, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            SmartPlaylistCommands.edit(id: self.playlistID, from: self)
        })
        edit.accessibilityIdentifier = "smartPlaylist.edit"
        let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self else { return completion([]) }
                completion(SmartPlaylistCommands.menu(id: self.playlistID, name: self.name, from: self).children)
            },
        ]))
        more.accessibilityLabel = String(localized: "More")
        more.accessibilityIdentifier = "smartPlaylist.more"
        navigationItem.rightBarButtonItems = [more, edit]
    }

    private var mosaicAlbums: [(title: String, artist: String)] {
        PlaylistCover.mosaicAlbums(tracks.map { (title: $0.albumTitle, artist: $0.artist) })
    }

    private func coverChanged(_ change: CoverChange) {
        guard mosaicAlbums.contains(where: { change.concerns($0.title) }) else { return }
        coverKeys = []
        updateCoverIfAlbumsChanged()
    }

    private func updateCoverIfAlbumsChanged() {
        let albums = mosaicAlbums
        let keys = albums.map { $0.title + "\u{0}" + $0.artist }
        guard keys != coverKeys else { return }
        coverKeys = keys
        coverGeneration += 1
        let generation = coverGeneration
        guard !albums.isEmpty else {
            mosaicView.setCovers([])
            return
        }
        var covers = [Int: UIImage]()
        var remaining = albums.count
        for (index, album) in albums.enumerated() {
            AlbumArtworkCache.shared.loadThumbnail(forAlbum: album.title, artist: album.artist) { [weak self] image in
                guard let self, self.coverGeneration == generation else { return }
                if let image { covers[index] = image }
                remaining -= 1
                if remaining == 0 { self.mosaicView.setCovers(albums.indices.compactMap { covers[$0] }) }
            }
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let url = dataSource.itemIdentifier(for: indexPath), let index = tracks.firstIndex(where: { $0.fileURL == url }) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        AudioPlayer.shared.play(tracks, startingAt: index, context: SmartPlaylistLibrary.context(id: playlistID, name: name))
    }

    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard let url = dataSource.itemIdentifier(for: indexPath), let track = tracksByURL[url] else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            return TrackContextMenu.build(
                for: track, in: self,
                push: { [weak self] controller in self?.navigationController?.pushViewController(controller, animated: true) },
                context: TrackContextMenu.Context()
            )
        }
    }

    private static func headerButton(title: String, systemImage: String, action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.image = UIImage(systemName: systemImage)
        configuration.imagePadding = 6
        configuration.baseForegroundColor = .flaccyLabel
        let button = WholeWordButton(configuration: configuration)
        button.titleFont = { .preferredFont(forTextStyle: .headline) }
        button.maximumContentSizeCategory = .accessibilityMedium
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }
}

private extension Array where Element: Hashable {

    /// The elements in order with each one kept once, so a diffable snapshot never sees a duplicate.
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}

private extension UIFont {

    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        let descriptor = fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        return UIFont(descriptor: descriptor, size: 0)
    }
}
