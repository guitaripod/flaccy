import FlaccyCore
import MidgarCore
import UIKit

extension UIButton.Configuration {

    /// The filled capsule that brings another device's music to this one.
    static func playHere() -> UIButton.Configuration {
        var configuration = UIButton.Configuration.filled()
        configuration.cornerStyle = .capsule
        configuration.title = PlayOnCopy.playHere
        configuration.baseForegroundColor = .flaccyOnAccent
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)
        configuration.titleLineBreakMode = .byTruncatingTail
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = .scaled(.subheadline, size: 14, weight: .semibold, maxSize: 24)
            return outgoing
        }
        return configuration
    }
}

/// The card over the mini player while another device plays and this one is quiet: the cover, the song, the device it plays on,
/// and Play Here to bring it over. A tap elsewhere takes control of that device, a swipe down or to the side or the cross puts
/// the card away, and holding it offers all three in words.
final class PlayOnOfferView: UIView {

    static let maximumWidth: CGFloat = 420
    var onDismiss: (() -> Void)?
    var onControl: (() -> Void)?
    var onPlayHere: (() -> Void)?

    private let glass = LiquidGlass.view(cornerRadius: 20)
    private let cover = CoverImageView()
    private let titleLabel = UILabel()
    private let deviceLabel = UILabel()
    private let playHere = UIButton(type: .system)
    private let close = UIButton(type: .system)
    private let row = UIStackView()
    private var card: PlayOnOfferCard?
    private var coverKey: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func build() {
        accessibilityIdentifier = "playOn.offer"
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.14
        layer.shadowOffset = CGSize(width: 0, height: 4)
        layer.shadowRadius = 12
        cover.contentMode = .scaleAspectFill
        cover.clipsToBounds = true
        cover.shapeAsCover(radius: 10)
        cover.backgroundColor = .flaccyTertiaryFill
        cover.tintColor = .flaccySecondaryLabel
        titleLabel.font = .scaled(.subheadline, size: 15, weight: .semibold, maxSize: 26)
        deviceLabel.font = .scaled(.footnote, size: 12, weight: .medium, maxSize: 21)
        deviceLabel.textColor = .flaccySecondaryLabel
        for label in [titleLabel, deviceLabel] {
            label.adjustsFontForContentSizeCategory = true
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
            label.isAccessibilityElement = false
        }
        playHere.configuration = .playHere()
        playHere.keepOwnWidth()
        playHere.accessibilityIdentifier = "playOn.offer.playHere"
        playHere.addAction(UIAction { [weak self] _ in self?.onPlayHere?() }, for: .touchUpInside)
        close.setImage(
            UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)), for: .normal
        )
        close.tintColor = .flaccySecondaryLabel
        close.accessibilityLabel = PlayOnCopy.notNow
        close.accessibilityIdentifier = "playOn.offer.notNow"
        close.keepOwnWidth()
        close.addAction(UIAction { [weak self] _ in self?.onDismiss?() }, for: .touchUpInside)

        let labels = UIStackView(arrangedSubviews: [titleLabel, deviceLabel])
        labels.axis = .vertical
        labels.spacing = 1
        for view in [cover, labels, playHere, close] { row.addArrangedSubview(view) }
        row.alignment = .center
        row.spacing = 10
        row.setCustomSpacing(2, after: playHere)
        for view in [glass, row] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            cover.widthAnchor.constraint(equalToConstant: 44),
            cover.heightAnchor.constraint(equalToConstant: 44),
            close.widthAnchor.constraint(equalToConstant: 36),
            close.heightAnchor.constraint(equalToConstant: 44),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
        isAccessibilityElement = false
        labels.isAccessibilityElement = true
        labels.accessibilityTraits = .button
        labels.accessibilityHint = PlayOnCopy.controlAction
        accessibilityElements = [labels, playHere, close]
        words = labels

        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        for direction in [UISwipeGestureRecognizer.Direction.down, .left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped))
            swipe.direction = direction
            addGestureRecognizer(swipe)
        }
        addInteraction(UIContextMenuInteraction(delegate: self))
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: Self, _) in view.arrange() }
        arrange()
    }

    private weak var words: UIView?

    /// At the largest text sizes the cover steps aside, so the song keeps the row beside the button.
    private func arrange() {
        cover.isHidden = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
    }

    func apply(_ card: PlayOnOfferCard) {
        guard card != self.card else { return }
        self.card = card
        titleLabel.text = card.title
        deviceLabel.attributedText = deviceLine(card)
        words?.accessibilityLabel = [card.title, card.artist].filter { !$0.isEmpty }.joinedByDots()
        words?.accessibilityValue = PlayOnCopy.playingOn(card.deviceName)
        playHere.configuration?.showsActivityIndicator = card.isMovingHere
        playHere.configuration?.title = card.isMovingHere ? nil : PlayOnCopy.playHere
        playHere.accessibilityLabel = PlayOnCopy.playHere
        playHere.isUserInteractionEnabled = !card.isMovingHere
        close.isHidden = card.isMovingHere
        showCover(of: card)
    }

    /// The device's symbol and name, as the mini player shows the device it controls; "Playing on" is left to VoiceOver.
    private func deviceLine(_ card: PlayOnOfferCard) -> NSAttributedString {
        let line = NSMutableAttributedString()
        let configuration = UIImage.SymbolConfiguration(pointSize: deviceLabel.font.pointSize, weight: .medium, scale: .small)
        if let symbol = UIImage(systemName: card.symbol, withConfiguration: configuration)?.withRenderingMode(.alwaysTemplate) {
            line.append(NSAttributedString(attachment: NSTextAttachment(image: symbol)))
            line.append(NSAttributedString(string: "\u{00A0}"))
        }
        line.append(NSAttributedString(string: card.deviceName))
        return line
    }

    private func showCover(of card: PlayOnOfferCard) {
        let key = "\(card.album)\u{0}\(card.artist)"
        guard key != coverKey || cover.image == nil else { return }
        coverKey = key
        cover.image = AlbumArtworkCache.shared.thumbnail(forAlbum: card.album, artist: card.artist) ?? UIImage(systemName: "music.note")
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: card.album, artist: card.artist) { [weak self] image in
            guard let self, self.coverKey == key, let image else { return }
            self.cover.image = image
        }
    }

    @objc private func tapped() {
        guard card?.isMovingHere == false else { return }
        onControl?()
    }

    @objc private func swiped() {
        guard card?.isMovingHere == false else { return }
        onDismiss?()
    }

    override func accessibilityPerformEscape() -> Bool {
        swiped()
        return true
    }
}

extension PlayOnOfferView: UIContextMenuInteractionDelegate {

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard card?.isMovingHere == false else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            UIMenu(children: [
                UIAction(title: PlayOnCopy.playHere, image: UIImage(systemName: PlayOnCopy.playHereSymbol)) { _ in self?.onPlayHere?() },
                UIAction(title: PlayOnCopy.controlAction, image: UIImage(systemName: PlayOnCopy.controlSymbol)) { _ in self?.onControl?() },
                UIAction(title: PlayOnCopy.notNow, image: UIImage(systemName: "xmark")) { _ in self?.onDismiss?() },
            ])
        }
    }
}
