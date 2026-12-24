import UIKit
import FlaccyCore
import MidgarCommerce
import MidgarCore

final class StreamingLinksViewController: UIViewController {

    private let content: FlaccyShareContent
    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private var appearanceRows: [UIView] = []
    private var hasAnimatedAppearance = false
    private var heroCover: AsyncImageView?
    private var heroBackdrop: ShareBackdropView?

    init(content: FlaccyShareContent) {
        self.content = content
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .flaccyGroupedBackground
        title = String(localized: "Share")

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .done,
            primaryAction: UIAction { [weak self] _ in
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                self?.dismiss(animated: true)
            }
        )

        setupLayout()
        buildContent()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        prepareAppearanceAnimationIfNeeded()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        runAppearanceAnimationIfNeeded()
    }

    private func setupLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        view.addSubview(scrollView)

        contentStack.axis = .vertical
        contentStack.spacing = 10
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 16),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 20),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -20),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -32),
            contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -40),
        ])
    }

    private func buildContent() {
        let hero = heroView()
        contentStack.addArrangedSubview(hero)
        contentStack.setCustomSpacing(22, after: hero)

        addSectionCaption(String(localized: "Shared from Flaccy"))
        let card = linkCard()
        contentStack.addArrangedSubview(card)
        appearanceRows.append(card)
        addSectionFooter(String(localized: "One link for every service."))

        if content.libraryTrack != nil || content.libraryAlbum != nil {
            contentStack.setCustomSpacing(24, after: contentStack.arrangedSubviews.last!)
            addSectionCaption(String(localized: "Library"))
            addLibraryRow()
        }

        guard !content.platformLinks.isEmpty else { return }
        contentStack.setCustomSpacing(24, after: contentStack.arrangedSubviews.last!)
        addSectionCaption(String(localized: "Available On"))

        for link in content.platformLinks {
            let row = GlassRow(
                icon: UIImage(systemName: link.iconName),
                iconTint: brandColor(fromHex: link.tintColorHex),
                title: link.displayName,
                subtitle: link.url.host()?.replacingOccurrences(of: "www.", with: ""),
                accessory: UIImage(systemName: "arrow.up.forward"),
                accessibilityLabel: String(localized: "Open in \(link.displayName)")
            )
            row.onTap = { [weak self] in self?.openPlatform(link) }
            row.menuProvider = { [weak self, weak row] in self?.linkMenu(for: link.url, label: link.displayName, source: row) }
            addRow(row)
        }
    }

    private func heroView() -> UIView {
        let hero = UIView()
        hero.translatesAutoresizingMaskIntoConstraints = false
        hero.layer.cornerRadius = 26
        hero.layer.cornerCurve = .continuous
        hero.clipsToBounds = true

        let backdrop = ShareBackdropView()
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        hero.addSubview(backdrop)
        heroBackdrop = backdrop
        loadBackdropArtwork()

        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
        blur.translatesAutoresizingMaskIntoConstraints = false
        hero.addSubview(blur)

        let scrim = ShareScrimView()
        scrim.translatesAutoresizingMaskIntoConstraints = false
        hero.addSubview(scrim)

        let cover = AsyncImageView()
        cover.translatesAutoresizingMaskIntoConstraints = false
        cover.contentMode = .scaleAspectFill
        cover.clipsToBounds = true
        cover.layer.cornerRadius = 18
        cover.layer.cornerCurve = .continuous
        cover.layer.borderWidth = 1
        cover.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        cover.layer.shadowColor = UIColor.black.cgColor
        cover.layer.shadowOpacity = 0.35
        cover.layer.shadowRadius = 22
        cover.layer.shadowOffset = CGSize(width: 0, height: 12)
        if let artwork = content.artwork {
            cover.image = artwork
        } else {
            let keys = content.artworkLookup
            cover.setAlbum(
                title: keys.title,
                artist: keys.artist,
                remoteURL: content.artworkURL?.absoluteString,
                placeholder: UIImage(systemName: "music.note")
            )
        }
        heroCover = cover

        let title = UILabel()
        title.text = content.title
        title.font = .preferredFont(forTextStyle: .title2).withWeight(.bold)
        title.textColor = .white
        title.textAlignment = .center
        title.setLines(2, large: 4)
        title.adjustsFontForContentSizeCategory = true

        let artist = UILabel()
        artist.text = content.artist
        artist.font = .preferredFont(forTextStyle: .subheadline)
        artist.textColor = UIColor.white.withAlphaComponent(0.82)
        artist.textAlignment = .center
        artist.setLines(2, large: 4)
        artist.adjustsFontForContentSizeCategory = true

        let labels = UIStackView(arrangedSubviews: [title, artist])
        labels.axis = .vertical
        labels.spacing = 4
        labels.alignment = .fill

        if let subtitle = content.subtitle, !subtitle.isEmpty {
            let facts = UILabel()
            facts.text = subtitle
            facts.font = .preferredFont(forTextStyle: .caption1)
            facts.textColor = UIColor.white.withAlphaComponent(0.6)
            facts.textAlignment = .center
            facts.setLines(2, large: 4)
            facts.adjustsFontForContentSizeCategory = true
            labels.addArrangedSubview(facts)
            labels.setCustomSpacing(8, after: artist)
        }

        let stack = UIStackView(arrangedSubviews: [cover, labels])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 18
        hero.addSubview(stack)

        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: hero.topAnchor),
            backdrop.leadingAnchor.constraint(equalTo: hero.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: hero.trailingAnchor),
            backdrop.bottomAnchor.constraint(equalTo: hero.bottomAnchor),
            blur.topAnchor.constraint(equalTo: hero.topAnchor),
            blur.leadingAnchor.constraint(equalTo: hero.leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: hero.trailingAnchor),
            blur.bottomAnchor.constraint(equalTo: hero.bottomAnchor),
            scrim.topAnchor.constraint(equalTo: hero.topAnchor),
            scrim.leadingAnchor.constraint(equalTo: hero.leadingAnchor),
            scrim.trailingAnchor.constraint(equalTo: hero.trailingAnchor),
            scrim.bottomAnchor.constraint(equalTo: hero.bottomAnchor),
            cover.widthAnchor.constraint(equalToConstant: 176),
            cover.heightAnchor.constraint(equalTo: cover.widthAnchor),
            stack.topAnchor.constraint(equalTo: hero.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: hero.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: hero.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: hero.bottomAnchor, constant: -24),
            labels.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        let ring = UIView()
        ring.translatesAutoresizingMaskIntoConstraints = false
        ring.isUserInteractionEnabled = false
        ring.layer.cornerRadius = 88
        ring.layer.borderWidth = 1
        ring.layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
        hero.addSubview(ring)
        NSLayoutConstraint.activate([
            ring.centerXAnchor.constraint(equalTo: cover.centerXAnchor),
            ring.centerYAnchor.constraint(equalTo: cover.centerYAnchor),
            ring.widthAnchor.constraint(equalToConstant: 196),
            ring.heightAnchor.constraint(equalTo: ring.widthAnchor),
        ])

        hero.isAccessibilityElement = false
        labels.isAccessibilityElement = true
        labels.accessibilityLabel = String(localized: "\(content.title) by \(content.artist)")
        labels.accessibilityTraits = .header

        appearanceRows.append(labels)
        return hero
    }

    /// The hero's blurred bed is the same cover the frame draws, so it follows the
    /// same precedence: what the share carried, then the library's own art for the
    /// release, then the page's artwork.
    private func loadBackdropArtwork() {
        if let artwork = content.artwork {
            heroBackdrop?.setImage(artwork)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            if let artwork = await content.libraryArtwork() {
                heroBackdrop?.setImage(artwork)
            } else if let artworkURL = content.artworkURL {
                heroBackdrop?.load(artworkURL)
            }
        }
    }

    private func linkCard() -> UIView {
        let card = LinkCard(
            host: FlaccyLink.host,
            path: content.link.pageURL.path,
            onOpen: { [weak self] in
                guard let self else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                UIApplication.shared.open(content.link.pageURL)
            },
            onCopy: { [weak self] in
                guard let self else { return }
                copyPageLink()
            },
            onShare: { [weak self] in
                guard let self else { return }
                shareURL(content.link.pageURL, label: content.link.displayText, from: nil)
            }
        )
        return card
    }

    private func addLibraryRow() {
        if let track = content.libraryTrack {
            let row = GlassRow(
                icon: UIImage(systemName: "play.fill"),
                iconTint: view.tintColor ?? .systemBlue,
                title: String(localized: "Play"),
                subtitle: [track.title, track.albumTitle].joinedByDots(),
                accessory: UIImage(systemName: "play.circle.fill"),
                accessibilityLabel: String(localized: "Play \(track.title) from your library")
            )
            row.onTap = { [weak self] in self?.play(track) }
            addRow(row)
            return
        }
        guard let album = content.libraryAlbum, !album.tracks.isEmpty else { return }
        let row = GlassRow(
            icon: UIImage(systemName: "play.fill"),
            iconTint: view.tintColor ?? .systemBlue,
            title: String(localized: "Play Album"),
            subtitle: albumSubtitle(album),
            accessory: UIImage(systemName: "play.circle.fill"),
            accessibilityLabel: String(localized: "Play \(album.title) from your library")
        )
        row.onTap = { [weak self] in self?.play(album) }
        addRow(row)
    }

    private func albumSubtitle(_ album: Album) -> String {
        [album.title, String(localized: "\(album.tracks.count) songs")].joinedByDots()
    }

    private func copyPageLink() {
        UIPasteboard.general.url = content.link.pageURL
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        MidgarLog.info("Copied flaccy link", category: .ui)
        ToastView.show(String(localized: "Link copied"), in: view, style: .success)
    }

    private func addSectionCaption(_ text: String) {
        let label = UILabel()
        label.text = text.localizedUppercase
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .flaccySecondaryLabel
        label.numberOfLines = 0
        label.accessibilityTraits = .header

        let container = UIStackView(arrangedSubviews: [label])
        container.layoutMargins = UIEdgeInsets(top: 0, left: 16, bottom: 2, right: 16)
        container.isLayoutMarginsRelativeArrangement = true
        contentStack.addArrangedSubview(container)
        appearanceRows.append(container)
    }

    private func addSectionFooter(_ text: String) {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .flaccySecondaryLabel
        label.numberOfLines = 0

        let container = UIStackView(arrangedSubviews: [label])
        container.layoutMargins = UIEdgeInsets(top: 2, left: 16, bottom: 0, right: 16)
        container.isLayoutMarginsRelativeArrangement = true
        contentStack.addArrangedSubview(container)
        appearanceRows.append(container)
    }

    private func addRow(_ row: GlassRow) {
        contentStack.addArrangedSubview(row)
        appearanceRows.append(row)
    }

    private func openPlatform(_ link: PlatformLink) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        MidgarLog.info("Opening \(link.displayName) link", category: .ui)
        UIApplication.shared.open(link.url)
    }

    private func play(_ track: Track) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        AudioPlayer.shared.play([track], startingAt: 0)
        dismiss(animated: true)
    }

    private func play(_ album: Album) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let context = PlaybackContext(kind: .album, id: album.id, title: album.title, subtitle: album.artist)
        AudioPlayer.shared.play(album.tracks, startingAt: 0, context: context)
        dismiss(animated: true)
    }

    private func shareURL(_ url: URL, label: String, from source: UIView?) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        MidgarLog.info("Sharing \(label) link", category: .ui)
        let text = String(localized: "\(content.title) by \(content.artist)")
        let activity = UIActivityViewController(activityItems: [text, url], applicationActivities: nil)
        activity.completionWithItemsHandler = { [weak self] _, completed, _, _ in
            guard completed, let self else { return }
            let underneath = presentingViewController
            dismiss(animated: true)
            ReviewPrompt.note(.good(.advocacy), from: underneath)
        }
        activity.anchorPopover(at: source, fallback: view)
        present(activity, animated: true)
    }

    private func copyURL(_ url: URL, label: String) {
        UIPasteboard.general.url = url
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        MidgarLog.info("Copied \(label) link", category: .ui)
        ToastView.show(String(localized: "\(label) link copied"), in: view, style: .success)
    }

    private func linkMenu(for url: URL, label: String, source: UIView?) -> UIMenu {
        let share = UIAction(title: String(localized: "Share"), image: UIImage(systemName: "square.and.arrow.up")) { [weak self, weak source] _ in
            self?.shareURL(url, label: label, from: source)
        }
        let copy = UIAction(title: String(localized: "Copy Link"), image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
            self?.copyURL(url, label: label)
        }
        let open = UIAction(title: String(localized: "Open"), image: UIImage(systemName: "safari")) { _ in
            MidgarLog.info("Opening \(label) link from menu", category: .ui)
            UIApplication.shared.open(url)
        }
        return UIMenu(children: [share, copy, open])
    }

    /// Resolves a brand hex to a dynamic color, lifting near-black brands
    /// (Tidal, Spinrilla) to `.flaccyLabel` so glyphs stay visible on glass in dark mode.
    private func brandColor(fromHex hex: UInt) -> UIColor {
        let red = CGFloat((hex >> 16) & 0xFF) / 255
        let green = CGFloat((hex >> 8) & 0xFF) / 255
        let blue = CGFloat(hex & 0xFF) / 255
        if max(red, green, blue) < 0.2 {
            return .flaccyLabel
        }
        return UIColor(red: red, green: green, blue: blue, alpha: 1)
    }

    private func prepareAppearanceAnimationIfNeeded() {
        guard !hasAnimatedAppearance, !UIAccessibility.isReduceMotionEnabled else { return }
        for row in appearanceRows {
            row.alpha = 0
            row.transform = CGAffineTransform(translationX: 0, y: 14)
        }
        heroCover?.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
        heroCover?.alpha = 0
    }

    private func runAppearanceAnimationIfNeeded() {
        guard !hasAnimatedAppearance else { return }
        hasAnimatedAppearance = true
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        if let heroCover {
            let cover = UIViewPropertyAnimator(duration: 0.55, dampingRatio: 0.78) {
                heroCover.transform = .identity
                heroCover.alpha = 1
            }
            cover.startAnimation()
        }
        for (index, row) in appearanceRows.enumerated() {
            let animator = UIViewPropertyAnimator(duration: 0.32, dampingRatio: 0.84) {
                row.alpha = 1
                row.transform = .identity
            }
            animator.startAnimation(afterDelay: min(Double(index) * 0.045 + 0.12, 0.72))
        }
    }
}

/// The flaccy link card: the host and path, with Copy, Share and a tap that
/// opens the page, on the same glass as every other row.
private final class LinkCard: UIControl {

    private let onCopy: () -> Void
    private let onShare: () -> Void

    init(host: String, path: String, onOpen: @escaping () -> Void, onCopy: @escaping () -> Void, onShare: @escaping () -> Void) {
        self.onCopy = onCopy
        self.onShare = onShare
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        onTap = onOpen

        let background: UIView
        if UIAccessibility.isReduceTransparencyEnabled {
            let solid = UIView()
            solid.backgroundColor = .flaccySecondaryGroupedBackground
            solid.layer.cornerRadius = 20
            solid.layer.cornerCurve = .continuous
            solid.clipsToBounds = true
            background = solid
        } else {
            background = LiquidGlass.view(cornerRadius: 20, interactive: true)
        }
        background.isUserInteractionEnabled = false
        background.translatesAutoresizingMaskIntoConstraints = false
        addSubview(background)

        let icon = UIImageView(image: UIImage(systemName: "waveform.badge.magnifyingglass"))
        icon.tintColor = .white
        icon.contentMode = .scaleAspectFit
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)

        let iconBadge = UIView()
        iconBadge.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.backgroundColor = UIColor(red: 0.45, green: 0.78, blue: 1, alpha: 1)
        iconBadge.layer.cornerRadius = 16
        iconBadge.layer.cornerCurve = .continuous
        iconBadge.addSubview(icon)
        icon.translatesAutoresizingMaskIntoConstraints = false

        let title = UILabel()
        title.text = host
        title.font = .preferredFont(forTextStyle: .headline)
        title.adjustsFontForContentSizeCategory = true
        title.adjustsFontSizeToFitWidth = true
        title.minimumScaleFactor = 0.75

        let subtitle = UILabel()
        subtitle.text = path
        subtitle.font = .preferredFont(forTextStyle: .caption1)
        subtitle.adjustsFontForContentSizeCategory = true
        subtitle.textColor = .flaccySecondaryLabel
        subtitle.lineBreakMode = .byTruncatingMiddle

        let labels = UIStackView(arrangedSubviews: [title, subtitle])
        labels.axis = .vertical
        labels.spacing = 2

        let copy = LinkCardButton(symbol: "doc.on.doc", accessibilityLabel: String(localized: "Copy Link"), action: onCopy)
        let share = LinkCardButton(symbol: "square.and.arrow.up", accessibilityLabel: String(localized: "Share"), action: onShare)
        let buttons = UIStackView(arrangedSubviews: [copy, share])
        buttons.axis = .horizontal
        buttons.spacing = 8
        buttons.setContentHuggingPriority(.required, for: .horizontal)
        buttons.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [iconBadge, labels, buttons])
        row.translatesAutoresizingMaskIntoConstraints = false
        row.spacing = 12
        row.alignment = .center
        addSubview(row)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: 64),
            background.topAnchor.constraint(equalTo: topAnchor),
            background.leadingAnchor.constraint(equalTo: leadingAnchor),
            background.trailingAnchor.constraint(equalTo: trailingAnchor),
            background.bottomAnchor.constraint(equalTo: bottomAnchor),
            iconBadge.widthAnchor.constraint(equalToConstant: 32),
            iconBadge.heightAnchor.constraint(equalToConstant: 32),
            icon.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            icon.heightAnchor.constraint(equalToConstant: 18),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
        ])

        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Open \(host) link")
        accessibilityTraits = .button
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: String(localized: "Copy Link")) { [weak self] _ in
                self?.onCopy()
                return true
            },
            UIAccessibilityCustomAction(name: String(localized: "Share")) { [weak self] _ in
                self?.onShare()
                return true
            },
        ]
        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var onTap: (() -> Void)?

    @objc private func handleTap() {
        onTap?()
    }

    override var isHighlighted: Bool {
        didSet {
            guard !UIAccessibility.isReduceMotionEnabled else { return }
            let animator = UIViewPropertyAnimator(duration: 0.18, dampingRatio: 0.84) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.98, y: 0.98) : .identity
            }
            animator.startAnimation()
        }
    }
}

private final class LinkCardButton: UIButton {

    init(symbol: String, accessibilityLabel: String, action: @escaping () -> Void) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: symbol)
        configuration.baseForegroundColor = .flaccyLabel
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8)
        self.configuration = configuration
        keepSymbolInStep(.body, size: 17, weight: .regular, maxSize: 21)
        self.accessibilityLabel = accessibilityLabel
        addAction(UIAction { _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        }, for: .touchUpInside)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(greaterThanOrEqualToConstant: 40),
            heightAnchor.constraint(equalToConstant: 40),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// The blurred cover behind the hero, drawn as layer contents so its own size
/// never decides the hero's height.
private final class ShareBackdropView: UIView {

    private let client = RemoteImageClient()

    override class var layerClass: AnyClass { CALayer.self }

    override init(frame: CGRect) {
        super.init(frame: frame)
        registerForTraitChanges([UITraitDisplayScale.self]) { (view: ShareBackdropView, _) in
            view.applyDisplayScale()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setImage(_ image: UIImage?) {
        guard let image, let contents = image.cgImage else { return }
        layer.contents = contents
        layer.contentsGravity = .resizeAspectFill
        layer.masksToBounds = true
        applyDisplayScale()
    }

    /// Draws the blurred cover at the resolution of the display this view is
    /// on right now, which moves with the window when the device opens or
    /// closes rather than being asked of the screen singleton.
    private func applyDisplayScale() {
        layer.contentsScale = traitCollection.displayScale
    }

    func load(_ url: URL) {
        let client = client
        Task { [weak self] in
            guard let (data, _) = try? await client.data(from: url),
                  let image = UIImage(data: data)
            else { return }
            self?.setImage(image)
        }
    }
}

/// A dark scrim over the blurred cover so white type reads on every artwork.
private final class ShareScrimView: UIView {

    override class var layerClass: AnyClass { CAGradientLayer.self }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        guard let gradient = layer as? CAGradientLayer else { return }
        gradient.colors = [
            UIColor.black.withAlphaComponent(0.18).cgColor,
            UIColor.black.withAlphaComponent(0.34).cgColor,
            UIColor.black.withAlphaComponent(0.66).cgColor,
        ]
        gradient.locations = [0, 0.5, 1]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// A full-width Liquid Glass row control: brand-tinted glyph, title, optional
/// subtitle and trailing accessory, press-down scale feedback, and a
/// long-press context menu supplied by `menuProvider`. Falls back to a solid
/// fill when Reduce Transparency is enabled.
private final class GlassRow: UIControl {

    var onTap: (() -> Void)?
    var menuProvider: (() -> UIMenu?)?

    private static let cornerRadius: CGFloat = 18

    init(
        icon: UIImage?,
        iconTint: UIColor,
        title: String,
        subtitle: String? = nil,
        accessory: UIImage? = UIImage(systemName: "chevron.forward"),
        accessibilityLabel: String
    ) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let background = Self.makeBackground()
        background.isUserInteractionEnabled = false
        addSubview(background)

        let iconView = UIImageView(image: icon)
        iconView.tintColor = iconTint
        iconView.contentMode = .scaleAspectFit
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 20, weight: .medium)

        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .preferredFont(forTextStyle: .body)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.setLines()

        let textStack = UIStackView(arrangedSubviews: [titleLabel])
        textStack.axis = .vertical
        textStack.spacing = 2

        if let subtitle {
            let subtitleLabel = UILabel()
            subtitleLabel.text = subtitle
            subtitleLabel.font = .preferredFont(forTextStyle: .caption2)
            subtitleLabel.adjustsFontForContentSizeCategory = true
            subtitleLabel.textColor = .flaccySecondaryLabel
            subtitleLabel.numberOfLines = 1
            subtitleLabel.lineBreakMode = .byTruncatingMiddle
            textStack.addArrangedSubview(subtitleLabel)
        }

        let accessoryView = UIImageView(image: accessory)
        accessoryView.tintColor = .flaccyTertiaryLabel
        accessoryView.contentMode = .scaleAspectFit
        accessoryView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        accessoryView.setContentHuggingPriority(.required, for: .horizontal)
        accessoryView.setContentCompressionResistancePriority(.required, for: .horizontal)

        let rowStack = UIStackView(arrangedSubviews: [iconView, textStack, accessoryView])
        rowStack.spacing = 14
        rowStack.alignment = .center
        rowStack.isUserInteractionEnabled = false
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        background.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rowStack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: 54),
            background.topAnchor.constraint(equalTo: topAnchor),
            background.leadingAnchor.constraint(equalTo: leadingAnchor),
            background.trailingAnchor.constraint(equalTo: trailingAnchor),
            background.bottomAnchor.constraint(equalTo: bottomAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 28),
            rowStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            rowStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            rowStack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            rowStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
        ])

        isAccessibilityElement = true
        self.accessibilityLabel = accessibilityLabel
        accessibilityTraits = .button

        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
        addInteraction(UIContextMenuInteraction(delegate: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { setPressed(isHighlighted) }
    }

    @objc private func handleTap() {
        onTap?()
    }

    private static func makeBackground() -> UIView {
        if UIAccessibility.isReduceTransparencyEnabled {
            let solid = UIView()
            solid.backgroundColor = .flaccySecondaryGroupedBackground
            solid.layer.cornerRadius = cornerRadius
            solid.layer.cornerCurve = .continuous
            solid.clipsToBounds = true
            return solid
        }
        return LiquidGlass.view(cornerRadius: cornerRadius, interactive: true)
    }

    private func setPressed(_ pressed: Bool) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let animator = UIViewPropertyAnimator(duration: 0.18, dampingRatio: 0.84) {
            self.transform = pressed ? CGAffineTransform(scaleX: 0.97, y: 0.97) : .identity
        }
        animator.startAnimation()
    }
}

extension GlassRow {

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let menuProvider else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menuProvider() }
    }
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        let descriptor = fontDescriptor.addingAttributes([
            .traits: [UIFontDescriptor.TraitKey.weight: weight]
        ])
        return UIFont(descriptor: descriptor, size: 0)
    }
}
