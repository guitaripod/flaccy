import UIKit

/// What the hero shows: the name set large over the artist's photo, or over their signature sleeve when there is no
/// photo, with who they are, their life, what the library holds and where they stand with the person.
struct ArtistHeroContent {
    var name: String
    var eyebrow: String?
    var lifeLine: String?
    var metaLine: String
    var standing: String?
    var photo: UIImage?
    var sleeve: UIImage?
    var accent: UIColor
}

/// The full-bleed top of the artist page. The photo fills the width under the navigation bar, drifts slower than the
/// page as it scrolls and stretches when pulled down; the words sit on a scrim at its foot.
final class ArtistHeroCell: UICollectionViewCell {

    var onPhotoTap: (() -> Void)?

    private let photoHost = UIView()
    private let photoView = UIImageView()
    private let sleeveBackdrop = UIImageView()
    private let sleeveBlur = UIVisualEffectView(effect: UIBlurEffect(style: .dark))
    private let sleeveView = UIImageView()
    private let topScrim = CAGradientLayer()
    private let bottomScrim = CAGradientLayer()
    private let eyebrowLabel = UILabel()
    private let nameLabel = UILabel()
    private let lifeLabel = UILabel()
    private let metaLabel = UILabel()
    private let standingLabel = UILabel()
    private let textStack = UIStackView()
    private var offset: CGFloat = 0
    private var hasPhoto = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false
        contentView.clipsToBounds = false
        photoHost.clipsToBounds = true
        contentView.addSubview(photoHost)

        sleeveBackdrop.contentMode = .scaleAspectFill
        sleeveBackdrop.clipsToBounds = true
        photoHost.addSubview(sleeveBackdrop)
        photoHost.addSubview(sleeveBlur)
        sleeveView.contentMode = .scaleAspectFill
        sleeveView.clipsToBounds = true
        sleeveView.layer.cornerRadius = 12
        sleeveView.layer.cornerCurve = .continuous
        photoHost.addSubview(sleeveView)

        photoView.contentMode = .scaleAspectFill
        photoView.clipsToBounds = true
        photoHost.addSubview(photoView)

        topScrim.colors = [UIColor.black.withAlphaComponent(0.55).cgColor, UIColor.clear.cgColor]
        bottomScrim.colors = [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.35).cgColor, UIColor.black.withAlphaComponent(0.88).cgColor]
        bottomScrim.locations = [0, 0.45, 1]
        photoHost.layer.addSublayer(topScrim)
        photoHost.layer.addSublayer(bottomScrim)

        eyebrowLabel.font = .scaled(.footnote, size: 13, weight: .semibold, maxSize: 20)
        eyebrowLabel.adjustsFontForContentSizeCategory = true
        nameLabel.font = .systemFont(ofSize: 52, weight: .heavy)
        nameLabel.textColor = .white
        nameLabel.numberOfLines = 2
        nameLabel.adjustsFontSizeToFitWidth = true
        nameLabel.minimumScaleFactor = 0.45
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.accessibilityTraits = .header
        lifeLabel.font = .scaled(.subheadline, size: 15, weight: .medium, maxSize: 24)
        lifeLabel.adjustsFontForContentSizeCategory = true
        lifeLabel.textColor = .white.withAlphaComponent(0.88)
        metaLabel.font = .scaled(.footnote, size: 13, weight: .regular, maxSize: 22)
        metaLabel.adjustsFontForContentSizeCategory = true
        metaLabel.textColor = .white.withAlphaComponent(0.68)
        standingLabel.font = .scaled(.footnote, size: 13, weight: .semibold, maxSize: 22)
        standingLabel.adjustsFontForContentSizeCategory = true
        for label in [lifeLabel, metaLabel, standingLabel] { label.numberOfLines = 2 }

        textStack.axis = .vertical
        textStack.alignment = .leading
        textStack.spacing = 4
        for view in [eyebrowLabel, nameLabel, lifeLabel, metaLabel, standingLabel] { textStack.addArrangedSubview(view) }
        textStack.setCustomSpacing(2, after: eyebrowLabel)
        textStack.setCustomSpacing(8, after: nameLabel)
        textStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(textStack)
        NSLayoutConstraint.activate([
            textStack.leadingAnchor.constraint(equalTo: contentView.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: contentView.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            textStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -18),
            nameLabel.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor, constant: -40),
        ])

        photoHost.isUserInteractionEnabled = true
        photoHost.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(photoTapped)))
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutPhoto()
    }

    func configure(with content: ArtistHeroContent) {
        eyebrowLabel.isHidden = content.eyebrow == nil
        eyebrowLabel.attributedText = content.eyebrow.map {
            NSAttributedString(string: $0.localizedUppercase, attributes: [.kern: 1.2, .foregroundColor: content.accent])
        }
        nameLabel.text = content.name
        lifeLabel.text = content.lifeLine
        lifeLabel.isHidden = content.lifeLine == nil
        metaLabel.text = content.metaLine
        metaLabel.isHidden = content.metaLine.isEmpty
        standingLabel.text = content.standing
        standingLabel.textColor = content.accent
        standingLabel.isHidden = content.standing == nil
        show(photo: content.photo, sleeve: content.sleeve)
        textStack.isAccessibilityElement = true
        textStack.accessibilityTraits = .header
        textStack.accessibilityLabel = [content.name, content.eyebrow, content.lifeLine, content.metaLine, content.standing]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        photoHost.isAccessibilityElement = content.photo != nil
        photoHost.accessibilityLabel = String(localized: "Photo of \(content.name)")
        photoHost.accessibilityTraits = .button
    }

    /// Moves the picture with the page: slower than the scroll as it leaves, stretched from the top when pulled down,
    /// and the words fade before they reach the bar.
    func follow(offset: CGFloat) {
        self.offset = offset
        layoutPhoto()
        let fadeDistance = max(1, bounds.height * 0.55)
        textStack.alpha = offset > 0 ? max(0, 1 - offset / fadeDistance) : 1
    }

    private func show(photo: UIImage?, sleeve: UIImage?) {
        let hadPhoto = hasPhoto
        hasPhoto = photo != nil
        let apply = { [self] in
            photoView.image = photo
            photoView.isHidden = photo == nil
            sleeveBackdrop.image = sleeve
            sleeveView.image = sleeve
            let showsSleeve = photo == nil && sleeve != nil
            sleeveBackdrop.isHidden = !showsSleeve
            sleeveBlur.isHidden = !showsSleeve
            sleeveView.isHidden = !showsSleeve
        }
        if photo != nil, !hadPhoto, window != nil, !UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with: photoHost, duration: 0.35, options: [.transitionCrossDissolve, .allowUserInteraction], animations: apply)
        } else {
            apply()
        }
    }

    private func layoutPhoto() {
        let height = bounds.height
        let width = bounds.width
        let pulled = min(0, offset)
        let drift = max(0, offset) * 0.45
        photoHost.frame = CGRect(x: 0, y: pulled + drift, width: width, height: height - pulled)
        photoView.frame = photoHost.bounds
        sleeveBackdrop.frame = photoHost.bounds.insetBy(dx: -40, dy: -40)
        sleeveBlur.frame = photoHost.bounds
        let side = min(width * 0.5, height * 0.52, 320)
        sleeveView.frame = CGRect(x: (width - side) / 2, y: max(60, (photoHost.bounds.height - side) / 2 - 40), width: side, height: side)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        topScrim.frame = CGRect(x: 0, y: 0, width: width, height: min(160, photoHost.bounds.height * 0.35))
        bottomScrim.frame = CGRect(x: 0, y: photoHost.bounds.height * 0.35, width: width, height: photoHost.bounds.height * 0.65)
        CATransaction.commit()
    }

    @objc private func photoTapped() {
        guard hasPhoto else { return }
        onPhotoTap?()
    }

    /// The hero's height for a page `size`: most of a phone's width, a calmer band on a wide window.
    static func height(for size: CGSize) -> CGFloat {
        let wide = size.width >= 700
        let proposed = wide ? size.height * 0.5 : size.width * 0.98
        return min(max(proposed, 340), wide ? 560 : 520)
    }
}

/// Play, Shuffle, Station and a menu of the rest, under the hero.
final class ArtistActionsCell: UICollectionViewCell {

    var onPlay: (() -> Void)?
    var onShuffle: (() -> Void)?
    var onStation: (() -> Void)?

    private let row = UIStackView()
    private let moreButton = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        let play = LiquidGlass.actionCapsule(title: String(localized: "Play"), systemImage: "play.fill", maximumPointSize: 22, symbolYields: true) { [weak self] in
            self?.onPlay?()
        }
        let shuffle = LiquidGlass.actionCapsule(title: String(localized: "Shuffle"), systemImage: "shuffle", maximumPointSize: 22, symbolYields: true) { [weak self] in
            self?.onShuffle?()
        }
        let station = LiquidGlass.iconCapsule(systemImage: "dot.radiowaves.left.and.right", accessibilityLabel: String(localized: "Start Station"), width: 48) { [weak self] in
            self?.onStation?()
        }
        station.accessibilityHint = String(localized: "Plays a station of similar music from your library")
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: "ellipsis", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        config.baseForegroundColor = .white
        moreButton.configuration = config
        moreButton.showsMenuAsPrimaryAction = true
        moreButton.accessibilityLabel = String(localized: "More")
        let more = LiquidGlass.capsule(hosting: moreButton, height: 48)
        more.widthAnchor.constraint(equalToConstant: 48).isActive = true

        let playPair = UIStackView(arrangedSubviews: [play, shuffle])
        playPair.spacing = 10
        playPair.distribution = .fillEqually
        row.addArrangedSubview(playPair)
        row.addArrangedSubview(station)
        row.addArrangedSubview(more)
        row.spacing = 10
        row.alignment = .center
        let grouped = LiquidGlass.grouping(row)
        grouped.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(grouped)
        let maxWidth = grouped.widthAnchor.constraint(lessThanOrEqualToConstant: 560)
        let fill = grouped.widthAnchor.constraint(equalTo: contentView.widthAnchor)
        fill.priority = .almostRequired
        NSLayoutConstraint.activate([
            grouped.topAnchor.constraint(equalTo: contentView.topAnchor),
            grouped.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            grouped.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            grouped.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor),
            maxWidth,
            fill,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(playable: Bool, menu: UIMenu) {
        row.arrangedSubviews.first?.isUserInteractionEnabled = playable
        row.arrangedSubviews.first?.alpha = playable ? 1 : 0.4
        moreButton.menu = menu
    }
}
