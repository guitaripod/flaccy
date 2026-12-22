import AppKit

/// Square artwork tile that resolves through the local album cache, then a
/// remote URL via the shared ImageCache, and finally the deterministic
/// placeholder gradient. Reuse-safe via a load token.
final class RemoteArtworkView: NSView {

    private let imageView = NSImageView()
    private let placeholder = CAGradientLayer()
    private var loadToken = UUID()
    private var localKey: (album: String, artist: String)?
    private var artworkObserver: ArtworkChangeObserver?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        artworkObserver = ArtworkChangeObserver { [weak self] in self?.coverChanged($0) }
        wantsLayer = true
        layer?.themedCornerRadius = 8
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.addSublayer(placeholder)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var cornerRadius: CGFloat = 8 {
        didSet { shapeAsCover(radius: cornerRadius) }
    }

    /// Whether the picture is a cover, which the worn theme shapes. An
    /// artist's photo keeps the circle it was given.
    var followsCoverShape = true {
        didSet { macCoverShaper?.keepsOwnShape = !followsCoverShape }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeholder.frame = bounds
        CATransaction.commit()
    }

    func configure(localAlbum: String?, localArtist: String?, remoteURL: String?, placeholderSeed: String) {
        let token = UUID()
        loadToken = token
        localKey = localAlbum.flatMap { album in localArtist.map { (album, $0) } }
        showPlaceholder(seed: placeholderSeed)

        if let localAlbum, let localArtist,
           let cached = AlbumArtworkCache.shared.thumbnail(forAlbum: localAlbum, artist: localArtist) {
            show(cached)
            return
        }
        if let remoteURL, let cached = ImageCache.shared.image(forKey: remoteURL) {
            show(cached)
            return
        }
        if let localAlbum, let localArtist {
            AlbumArtworkCache.shared.loadThumbnail(forAlbum: localAlbum, artist: localArtist) { [weak self] image in
                guard let self, self.loadToken == token else { return }
                if let image {
                    self.show(image)
                } else {
                    self.loadRemote(remoteURL, token: token)
                }
            }
            return
        }
        loadRemote(remoteURL, token: token)
    }

    /// Asks the local cache again when this album's cover was found or changed,
    /// leaving whatever is showing in place when the library has nothing for it.
    private func coverChanged(_ change: CoverChange) {
        guard let localKey, change.concerns(localKey.album) else { return }
        let token = loadToken
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: localKey.album, artist: localKey.artist) { [weak self] image in
            guard let self, self.loadToken == token, let image else { return }
            self.show(image)
        }
    }

    private func loadRemote(_ urlString: String?, token: UUID) {
        guard let urlString, !urlString.isEmpty, let url = URL(string: urlString) else { return }
        Task { [weak self] in
            var image = await ImageCache.shared.loadImage(forKey: urlString)
            if image == nil,
               let (data, response) = try? await RemoteImageClient().data(from: url),
               (response as? HTTPURLResponse)?.statusCode == 200,
               let fetched = ImageCache.shared.imageFromData(data) {
                ImageCache.shared.store(fetched, forKey: urlString)
                image = fetched
            }
            guard let self, self.loadToken == token, let image else { return }
            self.show(image)
        }
    }

    private func show(_ image: NSImage) {
        imageView.image = image
        placeholder.isHidden = true
    }

    private func showPlaceholder(seed: String) {
        imageView.image = nil
        placeholder.isHidden = false
        let (base, second) = PlaceholderGradient.colors(seed: seed)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeholder.colors = [base.cgColor, second.cgColor]
        placeholder.startPoint = CGPoint(x: 0, y: 1)
        placeholder.endPoint = CGPoint(x: 1, y: 0)
        placeholder.frame = bounds
        CATransaction.commit()
    }
}
