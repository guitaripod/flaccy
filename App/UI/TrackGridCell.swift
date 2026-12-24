import UIKit

/// A grid tile for a single track: album artwork with a quality pill and loved
/// heart overlay, and title / artist beneath. Mirrors AlbumCell's press language.
final class TrackGridCell: UICollectionViewCell {

    private let artworkContainer = UIView()
    private let artworkView = CoverImageView()
    private let titleLabel = UILabel()
    private lazy var titleRow = TitleWithChipView(titleLabel: titleLabel)
    private let artistLabel = UILabel()
    private let downloadedMark = DownloadedMarkView()
    private let qualityBadge = QualityBadgeView(size: .compact, liesOnCover: true)
    private let lovedBadge = UIImageView()
    private lazy var cover = CoverFeed { [weak self] image in self?.showCover(image) }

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
        artworkView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 28, weight: .ultraLight)
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        artworkContainer.addSubview(artworkView)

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

        titleLabel.font = .scaled(.footnote, size: 14, weight: .semibold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.setLines()
        titleLabel.lineBreakMode = .byTruncatingTail

        artistLabel.font = .scaled(.caption1, size: 12, weight: .regular)
        artistLabel.adjustsFontForContentSizeCategory = true
        artistLabel.textColor = .flaccySecondaryLabel
        artistLabel.setLines()
        artistLabel.lineBreakMode = .byTruncatingTail

        artistLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        downloadedMark.isHidden = true
        let artistRow = UIStackView(arrangedSubviews: [artistLabel, downloadedMark, UIView()])
        artistRow.axis = .horizontal
        artistRow.alignment = .center
        artistRow.spacing = 4
        artistRow.arrangedSubviews[2].setContentHuggingPriority(.fittingSizeLevel, for: .horizontal)
        artistRow.arrangedSubviews[2].setContentCompressionResistancePriority(.fittingSizeLevel, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [artworkContainer, titleRow, artistRow])
        stack.axis = .vertical
        stack.spacing = 6
        stack.setCustomSpacing(4, after: titleRow)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)

        let aspect = artworkContainer.heightAnchor.constraint(equalTo: artworkContainer.widthAnchor)
        aspect.priority = .defaultHigh

        NSLayoutConstraint.activate([
            aspect,
            artworkView.topAnchor.constraint(equalTo: artworkContainer.topAnchor),
            artworkView.leadingAnchor.constraint(equalTo: artworkContainer.leadingAnchor),
            artworkView.trailingAnchor.constraint(equalTo: artworkContainer.trailingAnchor),
            artworkView.bottomAnchor.constraint(equalTo: artworkContainer.bottomAnchor),
            qualityBadge.leadingAnchor.constraint(equalTo: artworkView.leadingAnchor, constant: 5),
            qualityBadge.bottomAnchor.constraint(equalTo: artworkView.bottomAnchor, constant: -5),
            qualityBadge.trailingAnchor.constraint(lessThanOrEqualTo: lovedBadge.leadingAnchor, constant: -4),
            lovedBadge.trailingAnchor.constraint(equalTo: artworkView.trailingAnchor, constant: -6),
            lovedBadge.bottomAnchor.constraint(equalTo: artworkView.bottomAnchor, constant: -6),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet {
            guard oldValue != isHighlighted else { return }
            let transform = isHighlighted ? CGAffineTransform(scaleX: 0.96, y: 0.96) : .identity
            guard !UIAccessibility.isReduceMotionEnabled else { contentView.transform = transform; return }
            UIViewPropertyAnimator(duration: isHighlighted ? 0.16 : 0.32, dampingRatio: isHighlighted ? 1 : 0.72) {
                self.contentView.transform = transform
            }.startAnimation()
        }
    }

    func configure(with track: Track, loved: Bool) {
        titleLabel.text = track.title
        artistLabel.text = track.artist
        let newMix = track.showsNewMix
        let download = track.downloadMark
        titleRow.setNewMix(newMix)
        downloadedMark.show(download)
        accessibilityLabel = TrackVersionCopy.accessibilityLabel("\(track.title), \(track.artist)", newMix: newMix, download: download)
        contentView.alpha = track.isUnavailableOffline ? 0.45 : 1
        qualityBadge.configure(with: track)
        lovedBadge.isHidden = !loved
        showCover(cover.follow(title: track.albumTitle, artist: track.artist))
    }

    private func showCover(_ image: UIImage?) {
        artworkView.contentMode = image == nil ? .center : .scaleAspectFill
        artworkView.image = image ?? UIImage(systemName: "music.note")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cover.stop()
        artworkView.image = nil
        titleLabel.text = nil
        artistLabel.text = nil
        titleRow.setNewMix(false)
        downloadedMark.isHidden = true
        contentView.alpha = 1
        accessibilityLabel = nil
        qualityBadge.isHidden = true
        lovedBadge.isHidden = true
        contentView.transform = .identity
    }
}
