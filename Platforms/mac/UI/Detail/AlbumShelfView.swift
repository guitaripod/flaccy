import AppKit
import FlaccyCore

/// Horizontal shelf of album cards used inside the artist detail; opens the
/// album detail on click and offers the canonical album context menu.
final class AlbumShelfView: NSView {

    var onOpenAlbum: ((Album) -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let stack = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        titleLabel.font = .systemFont(ofSize: 15, weight: .bold)
        titleLabel.textColor = MacColors.primaryLabel
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        stack.orientation = .horizontal
        stack.spacing = 18
        stack.alignment = .top
        stack.translatesAutoresizingMaskIntoConstraints = false

        let document = MacPageDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)

        scrollView.documentView = document
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.verticalScrollElasticity = .none
        scrollView.drawsBackground = false
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),

            scrollView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.heightAnchor.constraint(equalToConstant: 196),

            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            document.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
            document.heightAnchor.constraint(equalTo: scrollView.heightAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(title: String, albums: [Album]) {
        titleLabel.stringValue = title
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        isHidden = albums.isEmpty
        for album in albums {
            let card = AlbumShelfCard(album: album)
            card.onOpen = { [weak self] in self?.onOpenAlbum?(album) }
            stack.addArrangedSubview(card)
        }
    }
}

/// An album card on a detail page: its cover, its title and a second line,
/// the year on an artist's page or the artist where albums of many meet.
final class AlbumShelfCard: NSView {

    var onOpen: (() -> Void)?

    private let album: Album
    private let tile = ArtworkTileView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let yearLabel = NSTextField(labelWithString: "")
    private var artworkObserver: ArtworkChangeObserver?

    init(album: Album, subtitle: String? = nil) {
        self.album = album
        super.init(frame: .zero)
        artworkObserver = ArtworkChangeObserver { [weak self] in self?.coverChanged($0) }

        tile.cornerRadius = 10
        tile.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = album.title
        titleLabel.toolTip = album.title
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = MacColors.primaryLabel
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1

        let secondLine = subtitle ?? album.year
        yearLabel.stringValue = secondLine ?? ""
        yearLabel.toolTip = secondLine
        yearLabel.font = .systemFont(ofSize: 11)
        yearLabel.textColor = MacColors.secondaryLabel
        yearLabel.lineBreakMode = .byTruncatingTail
        yearLabel.maximumNumberOfLines = 1
        yearLabel.isHidden = secondLine == nil

        let labels = NSStackView(views: [titleLabel, yearLabel])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 1
        labels.translatesAutoresizingMaskIntoConstraints = false

        addSubview(tile)
        addSubview(labels)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 140),
            tile.topAnchor.constraint(equalTo: topAnchor),
            tile.leadingAnchor.constraint(equalTo: leadingAnchor),
            tile.trailingAnchor.constraint(equalTo: trailingAnchor),
            tile.heightAnchor.constraint(equalTo: tile.widthAnchor),
            labels.topAnchor.constraint(equalTo: tile.bottomAnchor, constant: 6),
            labels.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            labels.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            labels.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
        ])

        speak(as: .button, [album.title, secondLine].compactMap(\.self).joined(separator: ", "))
        tile.showPlaceholder(seed: album.id, shimmering: true)
        let expected = album.id
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: album.title, artist: album.artist) { [weak self] image in
            guard let self, self.album.id == expected else { return }
            if let image {
                self.tile.showImage(image)
            } else {
                self.tile.stopShimmer()
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func coverChanged(_ change: CoverChange) {
        guard change.concerns(album.title) else { return }
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: album.title, artist: album.artist) { [weak self] image in
            guard let self else { return }
            if let image {
                self.tile.showImage(image)
            } else {
                self.tile.showPlaceholder(seed: self.album.id, shimmering: false)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        onOpen?()
    }

    override func accessibilityPerformPress() -> Bool {
        press { [weak self] in self?.onOpen?() }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        MacTrackMenuFactory.menu(for: album, anchor: self)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}
