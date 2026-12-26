import MidgarCore
import UIKit

final class AlbumCell: UICollectionViewCell, CoverZoomSource {

    static let reuseID = "AlbumCell"

    private static let titleGap: CGFloat = 6
    private static let artistGap: CGFloat = 4
    private static let metaGap: CGFloat = 2

    private static func titleFont(for traits: UITraitCollection? = nil) -> UIFont {
        .scaled(.footnote, size: 14, weight: .semibold, maxSize: 30, compatibleWith: traits)
    }

    private static func artistFont(for traits: UITraitCollection? = nil) -> UIFont {
        .scaled(.caption1, size: 12, weight: .regular, maxSize: 26, compatibleWith: traits)
    }

    private static func metaFont(for traits: UITraitCollection? = nil) -> UIFont {
        .scaled(.caption2, size: 10, weight: .regular, maxSize: 22, compatibleWith: traits)
    }

    /// What the lines under the cover take for a reader with `traits`. A label measures them, since a theme gives labels a
    /// typeface of its own.
    static func captionHeight(for traits: UITraitCollection) -> CGFloat {
        let label = UILabel()
        let rows = [(titleFont(for: traits), traits.lines()), (artistFont(for: traits), 1), (metaFont(for: traits), 1)]
        return rows.reduce(titleGap + artistGap + metaGap) { height, row in
            label.font = row.0
            return height + (label.font.lineHeight * CGFloat(row.1)).rounded(.up)
        }
    }

    private let artworkContainer = UIView()

    var zoomCover: UIView? { artworkView }

    private let artworkView = CoverImageView()
    private let shimmerLayer = CAGradientLayer()
    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    private let metaLabel = UILabel()
    private let qualityBadge = QualityBadgeView(size: .compact, liesOnCover: true)
    private let lovedBadge = UIImageView()
    private lazy var cover = CoverFeed { [weak self] image in self?.receive(image) }

    /// A tile of the wall: the cover alone, square, edge to edge, with its
    /// title read out instead of shown.
    var isBareCover = false {
        didSet {
            guard oldValue != isBareCover else { return }
            titleLabel.isHidden = isBareCover
            artistLabel.isHidden = isBareCover
            qualityBadge.alpha = isBareCover ? 0 : 1
            artworkView.coverShaper?.isBare = isBareCover
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        artworkContainer.liftsUnderPointer(cornerRadius: 10)

        artworkContainer.layer.shadowColor = UIColor.black.cgColor
        artworkContainer.layer.shadowOpacity = 0.18
        artworkContainer.layer.shadowOffset = CGSize(width: 0, height: 4)
        artworkContainer.layer.shadowRadius = 10

        artworkView.contentMode = .scaleAspectFill
        artworkView.clipsToBounds = true
        artworkView.shapeAsCover(radius: 10, shadowHost: artworkContainer)
        artworkView.backgroundColor = .flaccySecondaryBackground
        artworkView.tintColor = .flaccyTertiaryLabel
        artworkView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 32, weight: .ultraLight)
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        artworkContainer.addSubview(artworkView)

        setupShimmerLayer()
        setupOverlayBadges()

        titleLabel.font = Self.titleFont()
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.setLines()
        titleLabel.lineBreakMode = .byTruncatingTail

        artistLabel.font = Self.artistFont()
        artistLabel.adjustsFontForContentSizeCategory = true
        artistLabel.textColor = .flaccySecondaryLabel
        artistLabel.numberOfLines = 1
        artistLabel.lineBreakMode = .byTruncatingTail

        metaLabel.font = Self.metaFont()
        metaLabel.adjustsFontForContentSizeCategory = true
        metaLabel.textColor = .flaccySecondaryLabel
        metaLabel.numberOfLines = 1
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.isHidden = true

        let stack = UIStackView(arrangedSubviews: [artworkContainer, titleLabel, artistLabel, metaLabel])
        stack.axis = .vertical
        stack.spacing = Self.titleGap
        stack.setCustomSpacing(Self.artistGap, after: titleLabel)
        stack.setCustomSpacing(Self.metaGap, after: artistLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)

        let aspectRatio = artworkContainer.heightAnchor.constraint(equalTo: artworkContainer.widthAnchor)
        aspectRatio.priority = .defaultHigh

        NSLayoutConstraint.activate([
            aspectRatio,
            artworkView.topAnchor.constraint(equalTo: artworkContainer.topAnchor),
            artworkView.leadingAnchor.constraint(equalTo: artworkContainer.leadingAnchor),
            artworkView.trailingAnchor.constraint(equalTo: artworkContainer.trailingAnchor),
            artworkView.bottomAnchor.constraint(equalTo: artworkContainer.bottomAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor),
        ])

        addInteraction(UIPointerInteraction(delegate: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet {
            guard oldValue != isHighlighted else { return }
            setPressed(isHighlighted)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        shimmerLayer.frame = artworkView.bounds
        shimmerLayer.cornerRadius = artworkView.layer.cornerRadius
    }

    func configure(with album: Album, qualityTrack: Track?, loved: Bool) {
        configure(with: album)
        qualityBadge.configure(with: qualityTrack)
        lovedBadge.isHidden = !loved
    }

    /// The cell with its own meta line in place of year and genre: "2016 · Album" on an artist's discography.
    func configure(with album: Album, meta: String) {
        configure(with: album)
        metaLabel.text = meta
        metaLabel.isHidden = meta.isEmpty || isBareCover
    }

    func configure(with album: Album) {
        titleLabel.text = album.title
        artistLabel.text = album.artist
        showCover(of: album)

        var metaParts: [String] = []
        if let year = album.year, !year.isEmpty { metaParts.append(year) }
        if let genre = album.genre, !genre.isEmpty { metaParts.append(genre) }
        metaLabel.text = metaParts.joinedByDots()
        metaLabel.isHidden = metaParts.isEmpty || isBareCover
        accessibilityLabel = isBareCover ? "\(album.title), \(album.artist)" : nil
        isAccessibilityElement = isBareCover
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cover.stop()
        endSkeleton()
        artworkView.image = nil
        titleLabel.text = nil
        artistLabel.text = nil
        metaLabel.text = nil
        metaLabel.isHidden = true
        qualityBadge.isHidden = true
        lovedBadge.isHidden = true
        contentView.transform = .identity
    }

    /// Springs the whole cell content down to 0.96 on touch and back on release,
    /// matching the Now Playing press language; instant under Reduce Motion.
    private func setPressed(_ pressed: Bool) {
        let transform = pressed ? CGAffineTransform(scaleX: 0.96, y: 0.96) : .identity
        guard !UIAccessibility.isReduceMotionEnabled else {
            contentView.transform = transform
            return
        }
        let animator = UIViewPropertyAnimator(duration: pressed ? 0.16 : 0.32, dampingRatio: pressed ? 1 : 0.72) {
            self.contentView.transform = transform
        }
        animator.startAnimation()
    }

    /// Adds the corner overlays: a quality pill on the lower-leading edge of the
    /// artwork and a loved heart on the lower-trailing edge.
    private func setupOverlayBadges() {
        qualityBadge.translatesAutoresizingMaskIntoConstraints = false
        qualityBadge.isHidden = true
        artworkContainer.addSubview(qualityBadge)

        lovedBadge.image = UIImage(
            systemName: "heart.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        )
        lovedBadge.tintColor = .systemPink
        lovedBadge.keepOwnWidth()
        lovedBadge.translatesAutoresizingMaskIntoConstraints = false
        lovedBadge.isHidden = true
        lovedBadge.layer.shadowColor = UIColor.black.cgColor
        lovedBadge.layer.shadowOpacity = 0.35
        lovedBadge.layer.shadowRadius = 3
        lovedBadge.layer.shadowOffset = .zero
        artworkContainer.addSubview(lovedBadge)

        NSLayoutConstraint.activate([
            qualityBadge.leadingAnchor.constraint(equalTo: artworkView.leadingAnchor, constant: 5),
            qualityBadge.bottomAnchor.constraint(equalTo: artworkView.bottomAnchor, constant: -5),
            qualityBadge.trailingAnchor.constraint(lessThanOrEqualTo: lovedBadge.leadingAnchor, constant: -4),
            lovedBadge.trailingAnchor.constraint(equalTo: artworkView.trailingAnchor, constant: -6),
            lovedBadge.bottomAnchor.constraint(equalTo: artworkView.bottomAnchor, constant: -6),
        ])
    }

    private func showCover(of album: Album) {
        if let image = cover.follow(title: album.title, artist: album.artist) ?? album.artwork {
            applyArtwork(image)
        } else if cover.isReading {
            beginSkeleton()
        } else {
            showPlaceholder()
        }
    }

    /// Fades in a cover that was read, or found since; an album without one wears the music note.
    private func receive(_ image: UIImage?) {
        guard let image else { return showPlaceholder() }
        endSkeleton()
        artworkView.contentMode = .scaleAspectFill
        artworkView.fadeIn(image)
    }

    private func applyArtwork(_ image: UIImage) {
        endSkeleton()
        artworkView.contentMode = .scaleAspectFill
        artworkView.image = image
    }

    private func showPlaceholder() {
        endSkeleton()
        artworkView.contentMode = .center
        artworkView.image = UIImage(systemName: "music.note")
    }

    private func setupShimmerLayer() {
        let base = UIColor.flaccyTertiaryFill.cgColor
        let highlight = UIColor.flaccyQuaternaryFill.cgColor
        shimmerLayer.colors = [base, highlight, base]
        shimmerLayer.locations = [0, 0.5, 1]
        shimmerLayer.startPoint = CGPoint(x: 0, y: 0.4)
        shimmerLayer.endPoint = CGPoint(x: 1, y: 0.6)
        shimmerLayer.cornerRadius = 10
        shimmerLayer.cornerCurve = .continuous
        shimmerLayer.isHidden = true
        artworkView.layer.addSublayer(shimmerLayer)
    }

    /// Shows an animated shimmer over the artwork slot while artwork resolves,
    /// falling back to a static fill under Reduce Motion.
    private func beginSkeleton() {
        artworkView.image = nil
        artworkView.contentMode = .scaleAspectFill
        shimmerLayer.isHidden = false
        shimmerLayer.frame = artworkView.bounds
        guard !UIAccessibility.isReduceMotionEnabled, shimmerLayer.animation(forKey: "shimmer") == nil else { return }
        let sweep = CABasicAnimation(keyPath: "locations")
        sweep.preferredFrameRateRange = MidgarFrameRate.drift.range()
        sweep.fromValue = [-1.0, -0.5, 0.0]
        sweep.toValue = [1.0, 1.5, 2.0]
        sweep.duration = 1.1
        sweep.repeatCount = .infinity
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        shimmerLayer.add(sweep, forKey: "shimmer")
    }

    private func endSkeleton() {
        shimmerLayer.removeAnimation(forKey: "shimmer")
        shimmerLayer.isHidden = true
    }
}
