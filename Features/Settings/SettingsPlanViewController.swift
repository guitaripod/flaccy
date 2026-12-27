import MidgarOffers
import MidgarPortal
import MidgarStage
import UIKit

/// What the plan page shows: the plan, the price or days left while there is something to buy, and the library it
/// stands for.
struct SettingsPlanFacts: Equatable {
    var state: EntitlementState
    var sentence: String?
    var albums: Int
    var tracks: Int
    var plays: Int?
    /// Lifetime is owned and a subscription will still be charged for (`PurchaseManager.renewsBesideLifetime`).
    var subscriptionRenews = false
}

/// Settings → the plan, on the stage the sidebar's Flaccy Pro card and the paywall stand on: the listener's most
/// played covers hung as a hand of cards in light that fills the whole page, behind the navigation bar to the bottom
/// edge, taking each front cover's colours as the hand moves on. Under the hand sit the album in front, the plan, the
/// library in numbers and the plan's actions. The light is one Metal view drawn on its own thread; it draws only while
/// the page is in a window, holds a single frame under Reduce Motion, spends less in Low Power Mode, and reads the
/// music's level only while a song plays and something already measures it.
final class SettingsPlanViewController: UIViewController {

    var onSeePlans: (() -> Void)?
    var onRestore: (() -> Void)?
    var onManageSubscription: (() -> Void)?

    private let backdrop = AmbientPaletteBackdropView()
    private let hero = MidgarHeroView(label: "Settings plan", look: PaywallHeroStage.sidebarLook)
    private lazy var meter = PaywallHeroMeter { [weak self] energy in self?.hero.energy = energy }
    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let stageSpace = UIView()
    private let frontAlbum = PaywallFrontAlbumView()
    private let captionLabel = UILabel()
    private let titleLabel = UILabel()
    private let bodyLabel = UILabel()
    private let statsStrip = UIStackView()
    private let albumsColumn = StatColumn()
    private let tracksColumn = StatColumn()
    private let playsColumn = StatColumn()
    private let seePlansButton = UIButton(configuration: .filled())
    private let passesButton = UIButton(configuration: .filled())
    private let restoreButton = UIButton(configuration: .plain())
    private let manageButton = UIButton(configuration: .plain())
    private lazy var stageHeight = stageSpace.heightAnchor.constraint(equalToConstant: Self.stageHeight(in: view.bounds.size))
    private let selectionFeedback = UISelectionFeedbackGenerator()
    private let impact = UIImpactFeedbackGenerator(style: .medium)

    private var facts: SettingsPlanFacts?
    private var albumsOnStage: [String: PaywallCover.Art] = [:]
    private var hangsCovers = false

    private static let paletteSeed = PaywallViewController.paletteSeed
    private static let readableWidth: CGFloat = 560

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        overrideUserInterfaceStyle = .dark
        view.accessibilityIdentifier = "settings.page.plan"
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.standardAppearance = Self.clearBar
        navigationItem.scrollEdgeAppearance = Self.clearBar
        navigationItem.compactAppearance = Self.clearBar
        buildStage()
        buildContent()
        backdrop.apply(ArtworkPaletteExtractor.fallbackPalette(seed: Self.paletteSeed), animated: false)
        facts.map(apply)
        NotificationCenter.default.addObserver(self, selector: #selector(passesDidChange), name: MidgarPasses.didChange, object: nil)
        Task { [weak self] in await self?.hangCovers() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        setBarsDark(true)
        meter.start()
        selectionFeedback.prepare()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        hero.pulse()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setBarsDark(false)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        meter.stop()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let height = Self.stageHeight(in: view.bounds.size)
        if abs(stageHeight.constant - height) > 0.5 { stageHeight.constant = height }
        scrollView.layoutIfNeeded()
        placeHero()
    }

    /// Shows `facts`, now or once the page has loaded.
    func show(_ facts: SettingsPlanFacts) {
        let wasPurchased = self.facts?.state.isPurchased ?? facts.state.isPurchased
        self.facts = facts
        guard isViewLoaded else { return }
        apply(facts)
        if facts.state.isPurchased, !wasPurchased { hero.celebrate() }
    }

    /// The navigation bar over the stage: no ground of its own, so the light rises behind it to the top edge.
    private static var clearBar: UINavigationBarAppearance {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.titleTextAttributes = [.foregroundColor: UIColor.white]
        return appearance
    }

    /// How tall the hand of covers stands on a page `size` big: two fifths of it, square at most on a narrow page,
    /// never so small that the covers turn into stamps.
    static func stageHeight(in size: CGSize) -> CGFloat {
        guard size.height > 0 else { return 300 }
        return min(max(size.height * 0.4, 220), size.width * 0.95, 440).rounded()
    }

    private func buildStage() {
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(backdrop)
        hero.surface = .dark
        hero.reachesTop = false
        view.addSubview(hero)
        hero.onFront = { [weak self] id in
            guard let self else { return }
            frontAlbum.show(albumsOnStage[id])
            tint(byCover: albumsOnStage[id])
        }
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    /// Hangs the hand where the stage's space stands in the scrolled page, and lets its light reach every edge of the
    /// page: up behind the navigation bar, out to both sides, and down to the bottom. The hero keeps one size while
    /// the page scrolls and only moves, so its drawable is never remade mid-scroll.
    private func placeHero() {
        let space = stageSpace.convert(stageSpace.bounds, to: view)
        guard space.width > 1, space.height > 1 else { return }
        let rest = space.offsetBy(dx: 0, dy: scrollView.contentOffset.y + scrollView.adjustedContentInset.top)
        let size = CGSize(width: view.bounds.width, height: space.height)
        if hero.bounds.size != size { hero.bounds = CGRect(origin: .zero, size: size) }
        hero.bleed = UIEdgeInsets(top: max(rest.minY, 0), left: 0, bottom: max(view.bounds.height - rest.maxY, 0), right: 0)
        hero.center = CGPoint(x: view.bounds.midX, y: space.midY)
        hero.isOutOfSight = space.maxY < 0
    }

    /// The listener's most played covers on the stage, the first one's colours on the page behind them. A library with
    /// no art hangs Flaccy's waveform in the paywall's palette.
    private func hangCovers() async {
        let hand = await PaywallCover.loadHand()
        guard let front = hand.first else {
            hero.show(PaywallHeroStage.waveform)
            return
        }
        hangsCovers = true
        albumsOnStage = Dictionary(hand.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        frontAlbum.show(front)
        tint(byCover: front)
        hero.show(PaywallHeroStage.cards(from: hand))
    }

    /// Washes the page behind the stage in `cover`'s colours, read once per cover and kept.
    private func tint(byCover cover: PaywallCover.Art?) {
        guard let cover else { return }
        ArtworkPaletteExtractor.palette(
            for: UIImage(cgImage: cover.image), cacheKey: cover.key, fallbackSeed: Self.paletteSeed
        ) { [weak self] palette in
            self?.backdrop.apply(palette, animated: true)
        }
    }

    @objc private func nextCover() {
        guard hangsCovers else { return }
        selectionFeedback.selectionChanged()
        hero.advance()
    }

    private func buildContent() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.backgroundColor = .clear
        scrollView.delegate = self
        view.addSubview(scrollView)

        contentStack.axis = .vertical
        contentStack.alignment = .fill
        contentStack.spacing = 10
        contentStack.isLayoutMarginsRelativeArrangement = true
        contentStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 24, bottom: 28, trailing: 24)
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)

        stageSpace.isAccessibilityElement = false
        stageSpace.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(nextCover)))
        stageHeight.isActive = true
        frontAlbum.addTarget(self, action: #selector(nextCover), for: .touchUpInside)

        configureText()
        configureStats()
        configureButtons()

        let arranged: [UIView] = [
            stageSpace, frontAlbum, captionLabel, titleLabel, bodyLabel, statsStrip, seePlansButton, passesButton, restoreButton, manageButton,
        ]
        arranged.forEach(contentStack.addArrangedSubview)
        contentStack.setCustomSpacing(4, after: stageSpace)
        contentStack.setCustomSpacing(20, after: frontAlbum)
        contentStack.setCustomSpacing(8, after: captionLabel)
        contentStack.setCustomSpacing(12, after: titleLabel)
        contentStack.setCustomSpacing(26, after: bodyLabel)
        contentStack.setCustomSpacing(26, after: statsStrip)
        contentStack.setCustomSpacing(8, after: seePlansButton)
        contentStack.setCustomSpacing(8, after: passesButton)
        contentStack.setCustomSpacing(0, after: restoreButton)

        let readable = contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor)
        readable.priority = .almostRequired
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            contentStack.centerXAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerXAnchor),
            contentStack.widthAnchor.constraint(lessThanOrEqualToConstant: Self.readableWidth),
            readable,
            contentStack.heightAnchor.constraint(greaterThanOrEqualTo: scrollView.safeAreaLayoutGuide.heightAnchor),
        ])
    }

    private func configureText() {
        captionLabel.adjustsFontForContentSizeCategory = true
        captionLabel.textAlignment = .center
        captionLabel.numberOfLines = 0

        titleLabel.font = .scaled(.largeTitle, size: 34, weight: .heavy)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityTraits = .header

        bodyLabel.font = .scaled(.body, size: 16, weight: .medium)
        bodyLabel.adjustsFontForContentSizeCategory = true
        bodyLabel.textColor = UIColor.white.withAlphaComponent(0.74)
        bodyLabel.textAlignment = .center
        bodyLabel.numberOfLines = 0
    }

    /// The library in three numbers on a pane of glass, so they read over any cover's colours.
    private func configureStats() {
        albumsColumn.configure(caption: String(localized: "Albums"))
        tracksColumn.configure(caption: String(localized: "Tracks"))
        playsColumn.configure(caption: String(localized: "Plays"))
        [albumsColumn, tracksColumn, playsColumn].forEach(statsStrip.addArrangedSubview)
        statsStrip.axis = .horizontal
        statsStrip.distribution = .fillEqually
        statsStrip.isLayoutMarginsRelativeArrangement = true
        statsStrip.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 14, leading: 8, bottom: 14, trailing: 8)
        let glass = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
        glass.layer.cornerRadius = 22
        glass.layer.cornerCurve = .continuous
        glass.clipsToBounds = true
        glass.isUserInteractionEnabled = false
        glass.translatesAutoresizingMaskIntoConstraints = false
        statsStrip.insertSubview(glass, at: 0)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: statsStrip.topAnchor),
            glass.leadingAnchor.constraint(equalTo: statsStrip.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: statsStrip.trailingAnchor),
            glass.bottomAnchor.constraint(equalTo: statsStrip.bottomAnchor),
        ])
    }

    private func configureButtons() {
        var plans = UIButton.Configuration.filled()
        plans.cornerStyle = .capsule
        plans.baseBackgroundColor = .white
        plans.baseForegroundColor = .black
        plans.contentInsets = NSDirectionalEdgeInsets(top: 16, leading: 24, bottom: 16, trailing: 24)
        plans.title = HomeCopy.seePlans
        plans.setWords(.headline, size: 17, weight: .bold, maxSize: 26)
        seePlansButton.configuration = plans
        seePlansButton.accessibilityIdentifier = "settings.plan.seePlans"
        seePlansButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            impact.impactOccurred()
            hero.pulse()
            onSeePlans?()
        }, for: .touchUpInside)

        var passes = UIButton.Configuration.filled()
        passes.cornerStyle = .capsule
        passes.baseBackgroundColor = UIColor.white.withAlphaComponent(0.16)
        passes.baseForegroundColor = .white
        passes.contentInsets = plans.contentInsets
        passes.titleAlignment = .center
        passesButton.configuration = passes
        passesButton.accessibilityIdentifier = "settings.plan.passes"
        passesButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            impact.impactOccurred()
            MidgarPassDoor.present(from: self)
        }, for: .touchUpInside)

        configureQuiet(restoreButton, title: HomeCopy.restorePurchases, identifier: "settings.restorePurchases") { [weak self] in
            self?.onRestore?()
        }
        configureQuiet(manageButton, title: String(localized: "Manage Subscription"), identifier: "settings.manageSubscription") { [weak self] in
            self?.onManageSubscription?()
        }
    }

    private func configureQuiet(_ button: UIButton, title: String, identifier: String, action: @escaping () -> Void) {
        var config = UIButton.Configuration.plain()
        config.title = title
        config.setWords(.subheadline, size: 15, weight: .semibold, maxSize: 22)
        config.baseForegroundColor = UIColor.white.withAlphaComponent(0.78)
        config.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        button.configuration = config
        button.accessibilityIdentifier = identifier
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    }

    private func apply(_ facts: SettingsPlanFacts) {
        let words = Self.words(for: facts)
        captionLabel.attributedText = NSAttributedString(
            string: words.name.localizedUppercase,
            attributes: [
                .font: UIFont.scaled(.caption1, size: 12, weight: .bold, maxSize: 20),
                .foregroundColor: UIColor.white.withAlphaComponent(0.7),
                .kern: 2.2,
            ]
        )
        titleLabel.text = words.title
        bodyLabel.text = words.body
        bodyLabel.isHidden = words.body.isEmpty
        albumsColumn.setValue(facts.albums.formatted())
        tracksColumn.setValue(facts.tracks.formatted())
        playsColumn.setValue(facts.plays?.formatted() ?? "")
        playsColumn.isHidden = facts.plays == nil
        seePlansButton.isHidden = !facts.state.leavesAPlanToTake
        restoreButton.isHidden = facts.state.isPurchased
        manageButton.isHidden = !facts.state.isSubscription && !facts.subscriptionRenews
        passesDidChange()
    }

    /// The way to an owner's passes, which this page has on the iPad too, where the sidebar is the system's.
    @objc private func passesDidChange() {
        passesButton.isHidden = facts?.state.isPurchased != true || !MidgarPassDoor.isOpen
        let row = MidgarPassDoor.row
        passesButton.configuration?.title = row.title
        passesButton.configuration?.subtitle = row.detail
        passesButton.configuration?.setWords(.headline, size: 17, weight: .bold, maxSize: 26)
    }

    /// The plan's name over the headline, the headline, and the line under it for `facts`.
    static func words(for facts: SettingsPlanFacts) -> (name: String, title: String, body: String) {
        switch facts.state {
        case .purchased(.lifetime):
            (String(localized: "Lifetime member"), String(localized: "Own your music.\nForever."), PaywallCopy.ownerLine(subscriptionRenews: facts.subscriptionRenews))
        case .purchased(let plan):
            (String(localized: "Flaccy Pro"), String(localized: "Flaccy Pro is active. Thank you."), PaywallCopy.subscriberLine(plan))
        case .trialNotStarted, .trial, .expired, .secondLookReady:
            (String(localized: "Flaccy Lifetime"), String(localized: "Own your music.\nForever."), facts.sentence ?? PaywallCopy.subhead)
        }
    }
}

extension SettingsPlanViewController: UIScrollViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        placeHero()
    }
}
