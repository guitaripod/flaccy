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

/// Keeps the card where it belongs: over the mini player, or over the tab bar while there is none, beside a docked sidebar and
/// the Now Playing column, and under the player as it opens.
@MainActor
final class PlayOnOfferDock {

    private static let gap: CGFloat = 8
    private static let inset: CGFloat = 12
    private let card = PlayOnOfferView()
    private weak var root: UIViewController?
    private weak var tabs: AppTabBarController?
    private weak var player: PlayerContainerViewController?
    private var observers: [NSObjectProtocol] = []
    private var isShown = false

    init(root: UIViewController, tabs: AppTabBarController, player: PlayerContainerViewController) {
        self.root = root
        self.tabs = tabs
        self.player = player
    }

    /// Puts the card under the player's view, so the player covers it as it opens, and starts following Play On.
    func install() {
        guard let root, let player else { return }
        card.isHidden = true
        root.view.insertSubview(card, belowSubview: player.view)
        let service = PlayOnService.shared
        card.onPlayHere = { [weak self] in
            guard let device = service.offer else { return }
            service.bringHere(from: device)
            self?.refresh()
        }
        card.onControl = {
            guard let device = service.offer else { return }
            service.control(device)
        }
        card.onDismiss = { service.declineOffer() }
        tabs?.onBarsStyleChange = { [weak self] in self?.dress() }
        dress()
        for name in [PlayOnService.didChange, AudioPlayer.trackDidChange, AudioPlayer.playbackStateDidChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        refresh()
    }

    /// Gives the card the look of the bars it floats over, which are dark over a page that is dark in every appearance: light
    /// glass over an album's page turned grey, and its words with it.
    private func dress() {
        card.overrideUserInterfaceStyle = tabs?.barsStyle ?? .unspecified
    }

    private func refresh() {
        guard let offer = PlayOnService.shared.offerCard else { return hide() }
        card.apply(offer)
        show()
    }

    private func show() {
        guard !isShown else { return place(animated: true) }
        isShown = true
        card.isHidden = false
        card.layer.removeAllAnimations()
        place(animated: false)
        MidgarLog.info("Play On offers the music of another device", category: .ui)
        let still = UIAccessibility.isReduceMotionEnabled
        card.alpha = 0
        card.transform = still ? .identity : CGAffineTransform(translationX: 0, y: 28).scaledBy(x: 0.96, y: 0.96)
        UIView.animate(
            withDuration: still ? 0.2 : 0.45, delay: 0, usingSpringWithDamping: still ? 1 : 0.84, initialSpringVelocity: 0,
            options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            self.card.alpha = 1
            self.card.transform = .identity
        }
    }

    private func hide() {
        guard isShown else { return }
        isShown = false
        tabs?.offerClearance = 0
        let still = UIAccessibility.isReduceMotionEnabled
        UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .curveEaseIn]) {
            self.card.alpha = 0
            if !still { self.card.transform = CGAffineTransform(translationX: 0, y: 24) }
        } completion: { [weak self] _ in
            guard let self, !self.isShown else { return }
            self.card.isHidden = true
            self.card.transform = .identity
        }
    }

    /// Lays the card out again after the window, the bars or the mini player moved.
    func place(animated: Bool = false) {
        guard isShown, let root, let tabs, let player, root.view.bounds.width > 0 else { return }
        let space: UIView = root.view
        let room = room(in: space, beside: tabs)
        let width = min(PlayOnOfferView.maximumWidth, room.width - Self.inset * 2)
        guard width > 0 else { return }
        let height = card.systemLayoutSizeFitting(
            CGSize(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        ).height
        let floor = player.view.convert(CGPoint(x: 0, y: player.restingFloor), to: space).y
        let frame = CGRect(x: room.midX - width / 2, y: floor - Self.gap - height, width: width, height: height)
        tabs.offerClearance = height + Self.gap * 2
        guard card.center != CGPoint(x: frame.midX, y: frame.midY) || card.bounds.size != frame.size else { return }
        let move = {
            self.card.bounds.size = frame.size
            self.card.center = CGPoint(x: frame.midX, y: frame.midY)
            self.card.layoutIfNeeded()
        }
        guard animated, card.center != .zero else { return UIView.performWithoutAnimation(move) }
        UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: move)
    }

    /// The part of the window the library shows in: beside a docked sidebar, a side bar and the Now Playing column.
    private func room(in space: UIView, beside tabs: AppTabBarController) -> CGRect {
        let whole = tabs.view.convert(tabs.view.bounds, to: space)
        let page = tabs.selectedViewController?.viewIfLoaded
        let insets = (page ?? tabs.view).safeAreaInsets
        let bars = tabs.barObstruction(in: space, safeArea: space.safeAreaInsets)
        let left = max(whole.minX + insets.left, bars.left)
        let right = min(whole.maxX - insets.right, space.bounds.maxX - bars.right)
        return CGRect(x: left, y: whole.minY, width: max(right - left, 0), height: whole.height)
    }
}
