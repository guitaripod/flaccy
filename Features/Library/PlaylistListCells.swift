import Combine
import MidgarCore
import FlaccyCore
import UIKit
import UniformTypeIdentifiers

/// A list row that may lead with an album's cover.
final class ListArtworkCell: UICollectionViewListCell, CoverZoomSource {

    private static let coverSide = CGSize(width: 44, height: 44)

    private lazy var cover = CoverFeed { [weak self] image in self?.redraw(with: image) }
    private var standIn: String?

    /// The list content draws its cover in an image view of its own.
    var zoomCover: UIView? {
        contentView.subviews.lazy.compactMap { ($0 as? UIImageView)?.shownCover }.first
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.highlightsUnderPointer(cornerRadius: 12)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        cover.stop()
    }

    /// Draws `content` behind the cover of `album`, or behind the symbol `standIn` while and when there is none.
    func show(_ content: UIListContentConfiguration, coverOf album: (title: String, artist: String)?, standIn: String) {
        self.standIn = standIn
        if album == nil { cover.stop() }
        draw(content, with: album.flatMap { cover.follow(title: $0.title, artist: $0.artist) })
    }

    /// Draws `content` alone.
    func show(_ content: UIListContentConfiguration) {
        cover.stop()
        contentConfiguration = content
    }

    private func redraw(with image: UIImage?) {
        guard let content = contentConfiguration as? UIListContentConfiguration else { return }
        draw(content, with: image)
    }

    private func draw(_ content: UIListContentConfiguration, with image: UIImage?) {
        var content = content
        content.imageProperties.maximumSize = Self.coverSide
        content.imageProperties.reservedLayoutSize = Self.coverSide
        content.image = image ?? standIn.flatMap(UIImage.init(systemName:))
        content.imageProperties.tintColor = image == nil ? .flaccyTertiaryLabel : nil
        contentConfiguration = content
    }
}

/// Maps library files to their tracks so a playlist's cover and editor can
/// name the albums it draws from. `prewarm` works out each playlist's cover
/// album off the main thread before the Playlists tab is opened; a cell that
/// arrives first still has the lookup without a database read on the main thread.
final class PlaylistAlbumIndex {

    nonisolated struct Entry: Sendable, Equatable {
        let hasCustomCover: Bool
        let album: AlbumKey?

        nonisolated struct AlbumKey: Sendable, Equatable {
            let title: String
            let artist: String
        }

        var albumTuple: (title: String, artist: String)? {
            album.map { ($0.title, $0.artist) }
        }
    }

    private var entries: [Int64: Entry] = [:]

    func invalidate() {
        entries.removeAll()
    }

    func cachedEntry(forPlaylist id: Int64) -> Entry? {
        entries[id]
    }

    /// Fills the cover entry for every playlist in the list and leaves the
    /// database work off the main thread.
    func prewarm(playlistIds: [Int64], tracks: [Track]) async {
        guard !playlistIds.isEmpty else { return }
        let built = await Task.detached(priority: .utility) { [tracks] () -> [Int64: Entry] in
            let lookup = Self.trackLookup(tracks)
            let root = LibraryPaths.root
            let covers = (try? DatabaseManager.shared.playlistIdsWithCovers()) ?? []
            var entries: [Int64: Entry] = [:]
            entries.reserveCapacity(playlistIds.count)
            for id in playlistIds {
                let records = (try? DatabaseManager.shared.fetchPlaylistTracks(playlistId: id)) ?? []
                let playlistTracks = records.compactMap { record -> Track? in
                    let url = RemoteTrackPath(path: record.trackFileURL)?.assetURL ?? root.appendingPathComponent(record.trackFileURL)
                    return lookup[url]
                }
                let key = PlaylistCover.singleAlbum(playlistTracks.map { (title: $0.albumTitle, artist: $0.artist) })
                entries[id] = Entry(
                    hasCustomCover: covers.contains(id),
                    album: key.map { Entry.AlbumKey(title: $0.title, artist: $0.artist) }
                )
            }
            return entries
        }.value
        guard tracks.count == Library.shared.allTracks.count else { return }
        entries = built
    }

    func tracks(forPlaylist id: Int64) async -> [Track] {
        let snapshot = Library.shared.allTracks
        let root = LibraryPaths.root
        return await Task.detached(priority: .userInitiated) { [snapshot] in
            let lookup = Self.trackLookup(snapshot)
            let records = (try? DatabaseManager.shared.fetchPlaylistTracks(playlistId: id)) ?? []
            return records.compactMap { record -> Track? in
                let url = RemoteTrackPath(path: record.trackFileURL)?.assetURL ?? root.appendingPathComponent(record.trackFileURL)
                return lookup[url]
            }
        }.value
    }

    func albumKey(forPlaylist id: Int64) async -> (title: String, artist: String)? {
        if let entry = entries[id] { return entry.albumTuple }
        let tracks = await tracks(forPlaylist: id)
        let key = PlaylistCover.singleAlbum(tracks.map { (title: $0.albumTitle, artist: $0.artist) })
        entries[id] = Entry(
            hasCustomCover: false,
            album: key.map { Entry.AlbumKey(title: $0.title, artist: $0.artist) }
        )
        return key
    }

    nonisolated private static func trackLookup(_ tracks: [Track]) -> [URL: Track] {
        Dictionary(tracks.map { ($0.fileURL, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

/// A playlist row's leading cover: the picture the person chose, else the
/// playlist's first album, with a music-note placeholder while empty. Loads
/// are generation-checked, so a cell that was reused while one was in flight
/// never receives it. A cover found or changed while the row is on show is
/// looked for again.
final class PlaylistThumbnailView: UIView {

    static let side = CGSize(width: 44, height: 44)

    private let artworkView = UIImageView()
    private let placeholderView = UIImageView()
    private var generation = 0
    private var titles: [String] = []
    private var lookAgain: (() -> Void)?
    private var artworkObserver: ArtworkChangeObserver?

    override init(frame: CGRect) {
        super.init(frame: CGRect(origin: .zero, size: Self.side))
        artworkObserver = ArtworkChangeObserver { [weak self] change in
            guard let self, titles.contains(where: change.concerns) else { return }
            lookAgain?()
        }
        isAccessibilityElement = false
        clipsToBounds = true
        shapeAsCover(radius: 8)

        artworkView.contentMode = .scaleAspectFill
        artworkView.clipsToBounds = true
        artworkView.isHidden = true
        addSubview(artworkView)

        placeholderView.image = UIImage(systemName: "music.note")
        placeholderView.tintColor = .flaccySecondaryLabel
        placeholderView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 18, weight: .thin)
        placeholderView.contentMode = .center
        placeholderView.backgroundColor = .flaccyTertiaryFill
        addSubview(placeholderView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize { Self.side }

    override func systemLayoutSizeFitting(
        _ targetSize: CGSize,
        withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority,
        verticalFittingPriority: UILayoutPriority
    ) -> CGSize {
        Self.side
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        artworkView.frame = bounds
        placeholderView.frame = bounds
    }

    func reset() {
        generation += 1
        titles = []
        lookAgain = nil
        show(nil)
    }

    func loadAlbum(_ albums: [(title: String, artist: String)]) {
        generation += 1
        titles = []
        lookAgain = { [weak self] in self?.loadAlbum(albums) }
        loadAlbumThumbnail(PlaylistCover.singleAlbum(albums), generation: generation)
    }

    func load(playlistId: Int64, index: PlaylistAlbumIndex) {
        generation += 1
        let current = generation
        let coverTitle = PlaylistCover.title(forPlaylist: playlistId)
        titles = [coverTitle]
        lookAgain = { [weak self] in self?.load(playlistId: playlistId, index: index) }
        if let custom = AlbumArtworkCache.shared.thumbnail(forAlbum: coverTitle, artist: PlaylistCover.artist) {
            show(custom)
            return
        }
        if let entry = index.cachedEntry(forPlaylist: playlistId) {
            if entry.hasCustomCover {
                AlbumArtworkCache.shared.loadThumbnail(forAlbum: coverTitle, artist: PlaylistCover.artist) { [weak self] custom in
                    guard let self, self.generation == current else { return }
                    if let custom {
                        self.show(custom)
                        return
                    }
                    self.loadAlbumThumbnail(entry.albumTuple, generation: current)
                }
            } else {
                loadAlbumThumbnail(entry.albumTuple, generation: current)
                AlbumArtworkCache.shared.loadThumbnail(forAlbum: coverTitle, artist: PlaylistCover.artist) { [weak self] custom in
                    guard let self, self.generation == current, let custom else { return }
                    self.show(custom)
                }
            }
            return
        }
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: coverTitle, artist: PlaylistCover.artist) { [weak self] custom in
            guard let self, self.generation == current else { return }
            if let custom {
                self.show(custom)
                return
            }
            Task { [weak self] in
                guard let self else { return }
                let key = await index.albumKey(forPlaylist: playlistId)
                self.loadAlbumThumbnail(key, generation: current)
            }
        }
    }

    private func loadAlbumThumbnail(_ key: (title: String, artist: String)?, generation current: Int) {
        guard generation == current else { return }
        guard let key else {
            show(nil)
            return
        }
        titles.append(key.title)
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: key.title, artist: key.artist) { [weak self] image in
            guard let self, self.generation == current else { return }
            self.show(image)
        }
    }

    /// The cover on show, or nil while the row wears its music note.
    var cover: UIImage? { artworkView.isHidden ? nil : artworkView.image }

    private func show(_ image: UIImage?) {
        artworkView.image = image
        artworkView.isHidden = image == nil
        placeholderView.isHidden = image != nil
    }
}

final class PlaylistListCell: UICollectionViewListCell, CoverZoomSource {

    let thumbnail = PlaylistThumbnailView()

    var zoomCover: UIView? { thumbnail }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.highlightsUnderPointer(cornerRadius: 12)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnail.reset()
    }
}

final class PlaylistFolderHeaderView: UICollectionReusableView {

    static let reuseIdentifier = "PlaylistFolderHeaderView"

    private let chevronView = UIImageView()
    private let titleLabel = UILabel()
    private let countLabel = UILabel()
    private var onToggle: (() -> Void)?
    private var menuProvider: (() -> UIMenu)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        chevronView.contentMode = .center
        chevronView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote, scale: .small)
        chevronView.tintColor = .flaccySecondaryLabel
        chevronView.keepOwnWidth()

        titleLabel.font = .scaled(.footnote, size: 13, weight: .semibold)
        titleLabel.textColor = .flaccySecondaryLabel
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.lineBreakMode = .byTruncatingTail

        countLabel.font = .scaled(.footnote, size: 13, weight: .regular)
        countLabel.textColor = .flaccySecondaryLabel
        countLabel.adjustsFontForContentSizeCategory = true
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [chevronView, titleLabel, countLabel])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -28),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])

        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        addInteraction(UIContextMenuInteraction(delegate: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configureFolder(
        id: Int64, name: String, count: Int, collapsed: Bool, onToggle: @escaping () -> Void,
        menuProvider: @escaping () -> UIMenu
    ) {
        chevronView.isHidden = false
        chevronView.image = UIImage(systemName: collapsed ? "chevron.forward" : "chevron.down")
        titleLabel.text = name
        countLabel.text = count == 1 ? String(localized: "1 playlist") : String(localized: "\(count) playlists")
        countLabel.isHidden = false
        self.onToggle = onToggle
        self.menuProvider = menuProvider
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = name
        accessibilityValue = count == 1 ? String(localized: "1 playlist") : String(localized: "\(count) playlists")
        accessibilityIdentifier = "library.playlistFolder.\(id)"
    }

    func configureRoot(title: String) {
        chevronView.isHidden = true
        titleLabel.text = title
        countLabel.isHidden = true
        onToggle = nil
        menuProvider = nil
        isAccessibilityElement = false
        accessibilityIdentifier = "library.playlistFolder.root"
    }

    @objc private func tapped() {
        onToggle?()
    }
}

extension PlaylistFolderHeaderView: UIContextMenuInteractionDelegate {

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard menuProvider != nil else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            self?.menuProvider?()
        }
    }
}

/// A stacked-artwork mosaic that lays out up to four distinct covers:
/// a 2x2 grid for four, a large-plus-column split for three, side-by-side
/// halves for two, a single full-bleed cover for one, and a music.note
/// placeholder tile when the playlist has no artwork at all. It serves the
/// playlist detail page's cover. The page alone says how large it is: its
/// covers bring no size of their own.
final class StackedArtworkMosaicView: UIView {

    private let contentContainer = UIView()
    private let placeholderPointSize: CGFloat

    var artworkLabel: String? {
        get { contentContainer.accessibilityLabel }
        set { contentContainer.accessibilityLabel = newValue }
    }

    /// The square of covers, which a page can grow out of. It has no background of its own: see `CoverImageView`.
    var artworkElement: UIView { contentContainer }

    init(cornerRadius: CGFloat = 20, showsShadow: Bool = true, placeholderPointSize: CGFloat = 56) {
        self.placeholderPointSize = placeholderPointSize
        super.init(frame: .zero)
        if showsShadow {
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowOpacity = 0.25
            layer.shadowOffset = CGSize(width: 0, height: 10)
            layer.shadowRadius = 24
        }

        contentContainer.shapeAsCover(radius: cornerRadius, shadowHost: showsShadow ? self : nil)
        contentContainer.clipsToBounds = true
        contentContainer.isAccessibilityElement = true
        contentContainer.accessibilityTraits = .image
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentContainer)

        NSLayoutConstraint.activate([
            contentContainer.topAnchor.constraint(equalTo: topAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setCovers([])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setCovers(_ covers: [UIImage]) {
        contentContainer.subviews.forEach { $0.removeFromSuperview() }
        let mosaic = buildMosaic(covers: covers)
        if covers.count > 1 { mosaic.backgroundColor = .flaccySecondaryBackground }
        mosaic.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(mosaic)
        NSLayoutConstraint.activate([
            mosaic.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            mosaic.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            mosaic.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            mosaic.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
        ])
    }

    private func buildMosaic(covers: [UIImage]) -> UIView {
        switch covers.count {
        case 0:
            return placeholderTile()
        case 1:
            return coverTile(covers[0])
        case 2:
            return rowStack([coverTile(covers[0]), coverTile(covers[1])])
        case 3:
            let column = columnStack([coverTile(covers[1]), coverTile(covers[2])])
            return rowStack([coverTile(covers[0]), column])
        default:
            let top = rowStack([coverTile(covers[0]), coverTile(covers[1])])
            let bottom = rowStack([coverTile(covers[2]), coverTile(covers[3])])
            return columnStack([top, bottom])
        }
    }

    private func rowStack(_ views: [UIView]) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = .horizontal
        stack.distribution = .fillEqually
        stack.spacing = 1
        return stack
    }

    private func columnStack(_ views: [UIView]) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = .vertical
        stack.distribution = .fillEqually
        stack.spacing = 1
        return stack
    }

    private func coverTile(_ image: UIImage) -> UIImageView {
        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.leaveSizeToPage()
        return imageView
    }

    private func placeholderTile() -> UIView {
        let tile = UIView()
        tile.backgroundColor = .flaccyTertiaryFill
        let symbol = UIImageView(image: UIImage(systemName: "music.note"))
        symbol.tintColor = .flaccySecondaryLabel
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: placeholderPointSize, weight: .thin)
        symbol.contentMode = .scaleAspectFit
        symbol.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(symbol)
        NSLayoutConstraint.activate([
            symbol.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            symbol.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
        ])
        return tile
    }
}
