import FlaccyCore
import MidgarCommerce
import MidgarCore
import MidgarStage
import SafariServices
import StoreKit
import UIKit

/// The lifetime-first paywall: a scrolling story — header, plan picker, what
/// the person has already set up, what the app does, the yearly disclosure —
/// under a pinned bar that always shows the price and the one button that
/// matters. Everything it sells comes from `PurchaseManager.offersToPresent`,
/// so the welcome-back price appears here only when the manager says it may.
final class PaywallViewController: UIViewController {

    private static let accent = QualityBadgeView.losslessTint

    private struct Feature {
        let symbolName: String
        let title: String
        let detail: String
        var needsModels = false
    }

    private static let features: [Feature] = [
        Feature(
            symbolName: "infinity",
            title: String(localized: "Gapless lossless playback"),
            detail: String(localized: "FLAC albums flow track to track with zero silence.")
        ),
        Feature(
            symbolName: "wand.and.stars",
            title: String(localized: "AI tag cleanup"),
            detail: String(localized: "Scrambled filenames become real titles, artists and albums."),
            needsModels: true
        ),
        Feature(
            symbolName: "dot.radiowaves.left.and.right",
            title: String(localized: "Last.fm scrobbling"),
            detail: String(localized: "Every listen counted, with an offline queue that never drops a play.")
        ),
        Feature(
            symbolName: "text.quote",
            title: String(localized: "Synced lyrics"),
            detail: String(localized: "Time-synced lyrics that follow along as you listen.")
        ),
        Feature(
            symbolName: "sparkles",
            title: String(localized: "Year in Music"),
            detail: String(localized: "A shareable recap built from your local play history.")
        ),
        Feature(
            symbolName: "applewatch",
            title: String(localized: "Standalone Apple Watch app"),
            detail: String(localized: "Sync tracks and play from your wrist, no phone needed.")
        ),
    ]

    private static let paletteSeed = "flaccy-lifetime"

    private let backdropView = AmbientPaletteBackdropView()
    private let heroView = MidgarHeroView(
        look: PaywallHeroStage.look(palette: ArtworkPaletteExtractor.fallbackPalette(seed: PaywallViewController.paletteSeed), followsCovers: false)
    )
    private lazy var heroHeight = heroView.heightAnchor.constraint(equalToConstant: PaywallHeroStage.height(inSheet: view.bounds.height))
    private lazy var heroMeter = PaywallHeroMeter { [weak self] energy in self?.heroView.energy = energy }
    private let frontAlbumView = PaywallFrontAlbumView()
    /// The albums whose covers hang on the hero, by card id.
    private var albumsOnHero: [String: PaywallCover.Art] = [:]
    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let planPicker = PlanPickerView()
    private let proofCard = PaywallProofCardView()
    private let yearlyFootnoteLabel = UILabel()
    private let statusLabel = UILabel()
    private let bottomBar = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterialDark))
    private let cheaperPlanLabel = UILabel()
    private let purchaseButton = UIButton(configuration: .filled())
    private let purchaseSublineLabel = UILabel()
    private let restoreButton = UIButton(configuration: .plain())

    private let impactMedium = UIImpactFeedbackGenerator(style: .medium)
    private let selectionFeedback = UISelectionFeedbackGenerator()
    private let notificationFeedback = UINotificationFeedbackGenerator()

    private var hasCelebrated = false
    private var barStack = UIStackView()
    private var barPlacementConstraints: [NSLayoutConstraint] = []
    private var isBarBeside: Bool?

    private var isTransacting = false {
        didSet { updateControlsForTransactionState() }
    }

    /// Where the paywall was opened from, as the funnel counts it.
    private var placement: MidgarSignal.Placement = .paywall
    /// What runs once a purchase made here has closed the paywall: the sidebar goes on to the item that opened it.
    private var onPurchase: (() -> Void)?

    static func presentSheet(from presenter: UIViewController, placement: MidgarSignal.Placement = .paywall, onPurchase: (() -> Void)? = nil) {
        let paywall = PaywallViewController()
        paywall.placement = placement
        paywall.onPurchase = onPurchase
        if let sheet = paywall.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        presenter.present(paywall, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .black
        setupBackdrop()
        setupBottomBar()
        setupScrollView()
        buildContent()
        updateBarPlacement()
        updateStatusLine()
        updateOffers()
        NotificationCenter.default.addObserver(
            self, selector: #selector(purchaseStateDidChange), name: PurchaseManager.stateDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(purchaseStateDidChange), name: PurchaseManager.entitlementsDidLoad, object: nil
        )
        Task { await lightHero() }
        Task {
            let manager = PurchaseManager.shared
            async let proof = manager.loadProof()
            await manager.loadOffersIfNeeded()
            await manager.loadLapsedOfferIfNeeded()
            updateOffers()
            manager.notePaywallShown(placement: placement)
            showProof(await proof)
        }
        MidgarLog.info("Paywall presented (state \(PurchaseManager.shared.state))", category: .purchases)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateBarPlacement()
        let height = PaywallHeroStage.height(inSheet: view.bounds.height)
        if heroHeight.constant != height { heroHeight.constant = height }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        heroMeter.start()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        heroMeter.stop()
    }

    @objc private func purchaseStateDidChange() {
        updateStatusLine()
        updateOffers()
        guard PurchaseManager.shared.state.isPurchased, presentedViewController == nil, !isTransacting else { return }
        finishAfterPurchase()
    }

    private func setupBackdrop() {
        backdropView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(backdropView)
        NSLayoutConstraint.activate([
            backdropView.topAnchor.constraint(equalTo: view.topAnchor),
            backdropView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdropView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backdropView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        backdropView.apply(
            ArtworkPaletteExtractor.fallbackPalette(seed: Self.paletteSeed),
            animated: false
        )
    }

    /// The price, the button, its promise and Restore live over the scroll view
    /// on a material bar, so the offer is on screen whatever the person is reading.
    private func setupBottomBar() {
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bottomBar)

        let hairline = UIView()
        hairline.backgroundColor = UIColor.white.withAlphaComponent(0.12)
        hairline.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.contentView.addSubview(hairline)

        configureCheaperPlanLabel()
        configurePurchaseButton()
        configurePurchaseSubline()
        configureRestoreButton()

        let stack = UIStackView(arrangedSubviews: [cheaperPlanLabel, purchaseButton, purchaseSublineLabel, restoreButton])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 8
        stack.setCustomSpacing(2, after: purchaseSublineLabel)
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 12, left: 24, bottom: 4, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            hairline.topAnchor.constraint(equalTo: bottomBar.contentView.topAnchor),
            hairline.leadingAnchor.constraint(equalTo: bottomBar.contentView.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: bottomBar.contentView.trailingAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 0.5),
        ])
        barStack = stack
    }

    /// Tall, the price and button sit in a bar under the story. Short and
    /// wide there is no height to spare for a bar, so the same bar becomes a
    /// column beside the story and the plans keep the full height.
    private func updateBarPlacement() {
        let wide = view.bounds.width > view.bounds.height * 1.2
        guard wide != isBarBeside else { return }
        isBarBeside = wide
        NSLayoutConstraint.deactivate(barPlacementConstraints)
        let safe = view.safeAreaLayoutGuide
        if wide {
            barPlacementConstraints = [
                bottomBar.topAnchor.constraint(equalTo: view.topAnchor),
                bottomBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                bottomBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                bottomBar.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.38),
                scrollTrailing(equalTo: bottomBar.leadingAnchor),
                scrollBottom(equalTo: view.bottomAnchor),
                barStack.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
                barStack.leadingAnchor.constraint(equalTo: bottomBar.contentView.leadingAnchor),
                barStack.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            ]
        } else {
            barPlacementConstraints = [
                bottomBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                bottomBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                bottomBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                scrollTrailing(equalTo: view.trailingAnchor),
                scrollBottom(equalTo: bottomBar.topAnchor),
                barStack.topAnchor.constraint(equalTo: bottomBar.contentView.topAnchor),
                barStack.leadingAnchor.constraint(equalTo: bottomBar.contentView.leadingAnchor),
                barStack.trailingAnchor.constraint(equalTo: bottomBar.contentView.trailingAnchor),
                barStack.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            ]
        }
        NSLayoutConstraint.activate(barPlacementConstraints)
    }

    private func scrollTrailing(equalTo anchor: NSLayoutXAxisAnchor) -> NSLayoutConstraint {
        scrollView.trailingAnchor.constraint(equalTo: anchor)
    }

    private func scrollBottom(equalTo anchor: NSLayoutYAxisAnchor) -> NSLayoutConstraint {
        scrollView.bottomAnchor.constraint(equalTo: anchor)
    }

    private func setupScrollView() {
        scrollView.alwaysBounceVertical = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(scrollView, belowSubview: bottomBar)

        contentStack.axis = .vertical
        contentStack.spacing = 14
        contentStack.isLayoutMarginsRelativeArrangement = true
        contentStack.layoutMargins = UIEdgeInsets(top: 28, left: 24, bottom: 24, right: 24)
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])
    }

    private func buildContent() {
        let header = makeHeaderView()
        contentStack.addArrangedSubview(header)
        contentStack.setCustomSpacing(24, after: header)

        planPicker.onSelectionChange = { [weak self] plan in
            self?.selectionFeedback.selectionChanged()
            self?.heroView.pulse()
            self?.updatePurchaseButtonTitle()
            self?.setCheaperPlanLineShown(plan == .yearly && self?.cheaperPlanLabel.text != nil)
        }
        contentStack.addArrangedSubview(planPicker)
        contentStack.setCustomSpacing(16, after: planPicker)

        proofCard.isHidden = true
        proofCard.alpha = 0
        contentStack.addArrangedSubview(proofCard)
        contentStack.setCustomSpacing(16, after: proofCard)

        let featureCard = makeFeatureCard()
        contentStack.addArrangedSubview(featureCard)
        contentStack.setCustomSpacing(18, after: featureCard)

        configureYearlyFootnote()
        contentStack.addArrangedSubview(yearlyFootnoteLabel)
        contentStack.setCustomSpacing(14, after: yearlyFootnoteLabel)

        configureStatusLabel()
        contentStack.addArrangedSubview(statusLabel)
        contentStack.setCustomSpacing(10, after: statusLabel)

        contentStack.addArrangedSubview(makeLegalLinksRow())
    }

    private func makeLegalLinksRow() -> UIView {
        let row = UIStackView(arrangedSubviews: [
            makeLegalLinkButton(title: String(localized: "Privacy Policy"), url: LegalLinks.privacyURL),
            makeLegalLinkButton(title: String(localized: "Terms of Use"), url: LegalLinks.termsURL),
        ])
        row.axis = .horizontal
        row.spacing = 12
        row.alignment = .center

        let container = UIStackView(arrangedSubviews: [row])
        container.axis = .vertical
        container.alignment = .center
        return container
    }

    private func makeLegalLinkButton(title: String, url: URL) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.attributedTitle = AttributedString(
            title,
            attributes: AttributeContainer([.font: UIFont.scaled(.footnote, size: 13, weight: .regular)])
        )
        config.baseForegroundColor = UIColor.white.withAlphaComponent(0.55)
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
        let button = UIButton(configuration: config)
        button.addAction(UIAction { [weak self] _ in
            self?.presentLegalPage(url)
        }, for: .touchUpInside)
        return button
    }

    private func presentLegalPage(_ url: URL) {
        let safari = SFSafariViewController(url: url)
        safari.preferredControlTintColor = Self.accent
        present(safari, animated: true)
    }

    private func makeHeaderView() -> UIView {
        let captionLabel = UILabel()
        captionLabel.attributedText = NSAttributedString(
            string: String(localized: "FLACCY LIFETIME"),
            attributes: [
                .font: UIFont.scaled(.caption1, size: 12, weight: .bold),
                .foregroundColor: UIColor.white.withAlphaComponent(0.65),
                .kern: 2.2,
            ]
        )
        captionLabel.adjustsFontForContentSizeCategory = true
        captionLabel.textAlignment = .center

        let titleLabel = UILabel()
        titleLabel.text = String(localized: "Own your music.\nForever.")
        titleLabel.font = .scaled(.largeTitle, size: 34, weight: .heavy)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 0
        titleLabel.textAlignment = .center
        titleLabel.accessibilityTraits = .header

        heroView.surface = .dark
        heroHeight.isActive = true
        frontAlbumView.addTarget(self, action: #selector(showNextCover), for: .touchUpInside)
        heroView.onFront = { [weak self] id in
            guard let self else { return }
            frontAlbumView.show(albumsOnHero[id])
        }
        let stack = UIStackView(arrangedSubviews: [heroView, frontAlbumView, captionLabel, titleLabel])
        stack.axis = .vertical
        stack.spacing = 8
        stack.setCustomSpacing(2, after: heroView)
        stack.setCustomSpacing(12, after: frontAlbumView)
        return stack
    }

    @objc private func showNextCover() {
        heroView.advance()
    }

    /// Hangs the listener's most played covers on the hero, names the one in front under it and tints the whole
    /// sheet with the first cover's colours. A library with no art gets Flaccy's waveform, lit by the paywall's
    /// own palette, and no name.
    private func lightHero() async {
        let hand = await PaywallCover.loadHand()
        guard let front = hand.first else {
            heroView.show(PaywallHeroStage.waveform)
            return
        }
        heroView.look = PaywallHeroStage.look(palette: ArtworkPaletteExtractor.fallbackPalette(seed: Self.paletteSeed), followsCovers: true)
        albumsOnHero = Dictionary(hand.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        frontAlbumView.show(front)
        heroView.show(PaywallHeroStage.cards(from: hand))
        ArtworkPaletteExtractor.palette(
            for: UIImage(cgImage: front.image), cacheKey: front.key, fallbackSeed: Self.paletteSeed
        ) { [weak self] palette in
            self?.backdropView.apply(palette, animated: true)
        }
    }

    private func makeFeatureCard() -> UIView {
        let card = PaywallCardView()
        let stack = UIStackView(arrangedSubviews: Self.features.filter { !$0.needsModels || FlaccyModelRegion.modelsAvailable }.map(makeFeatureRow))
        stack.axis = .vertical
        stack.spacing = 16
        card.install(stack)
        return card
    }

    private func makeFeatureRow(_ feature: Feature) -> UIView {
        let tile = UIView()
        tile.backgroundColor = Self.accent.withAlphaComponent(0.14)
        tile.layer.themedCornerRadius = 10
        tile.layer.cornerCurve = .continuous
        tile.translatesAutoresizingMaskIntoConstraints = false

        let symbolView = UIImageView(
            image: UIImage(
                systemName: feature.symbolName,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            )
        )
        symbolView.tintColor = Self.accent.withAlphaComponent(0.9)
        symbolView.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(symbolView)
        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: 34),
            tile.heightAnchor.constraint(equalToConstant: 34),
            symbolView.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            symbolView.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
        ])

        let titleLabel = UILabel()
        titleLabel.text = feature.title
        titleLabel.font = .scaled(.subheadline, size: 15, weight: .semibold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 0

        let detailLabel = UILabel()
        detailLabel.text = feature.detail
        detailLabel.font = .scaled(.footnote, size: 13, weight: .regular)
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.textColor = UIColor.white.withAlphaComponent(0.6)
        detailLabel.numberOfLines = 0

        let textStack = UIStackView(arrangedSubviews: [titleLabel, detailLabel])
        textStack.axis = .vertical
        textStack.spacing = 2

        let row = UIStackView(arrangedSubviews: [tile, textStack])
        row.axis = .horizontal
        row.spacing = 12
        row.alignment = .center
        row.isAccessibilityElement = true
        row.accessibilityLabel = "\(feature.title). \(feature.detail)"
        return row
    }

    private func configurePurchaseButton() {
        var config = UIButton.Configuration.filled()
        config.baseBackgroundColor = .white
        config.baseForegroundColor = .black
        config.cornerStyle = .capsule
        purchaseButton.configuration = config
        purchaseButton.accessibilityIdentifier = "paywall.purchase"
        purchaseButton.heightAnchor.constraint(equalToConstant: 54).isActive = true
        purchaseButton.addAction(UIAction { [weak self] _ in
            self?.handlePurchaseTap()
        }, for: .touchUpInside)
    }

    private func configureCheaperPlanLabel() {
        cheaperPlanLabel.font = .scaled(.subheadline, size: 15, weight: .semibold)
        cheaperPlanLabel.adjustsFontForContentSizeCategory = true
        cheaperPlanLabel.textColor = .white
        cheaperPlanLabel.textAlignment = .center
        cheaperPlanLabel.numberOfLines = 0
        cheaperPlanLabel.isHidden = true
        cheaperPlanLabel.alpha = 0
        cheaperPlanLabel.accessibilityIdentifier = "paywall.cheaperPlan"
    }

    private func configurePurchaseSubline() {
        purchaseSublineLabel.font = .scaled(.footnote, size: 13, weight: .medium)
        purchaseSublineLabel.adjustsFontForContentSizeCategory = true
        purchaseSublineLabel.textColor = UIColor.white.withAlphaComponent(0.7)
        purchaseSublineLabel.textAlignment = .center
        purchaseSublineLabel.numberOfLines = 0
    }

    private func configureRestoreButton() {
        var config = UIButton.Configuration.plain()
        config.attributedTitle = AttributedString(
            String(localized: "Restore Purchases"),
            attributes: AttributeContainer([.font: UIFont.scaled(.subheadline, size: 15, weight: .medium)])
        )
        config.baseForegroundColor = UIColor.white.withAlphaComponent(0.7)
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8)
        restoreButton.configuration = config
        restoreButton.accessibilityIdentifier = "paywall.restore"
        restoreButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        restoreButton.addAction(UIAction { [weak self] _ in
            self?.handleRestoreTap()
        }, for: .touchUpInside)
    }

    private func configureYearlyFootnote() {
        yearlyFootnoteLabel.font = .scaled(.caption1, size: 12, weight: .regular)
        yearlyFootnoteLabel.adjustsFontForContentSizeCategory = true
        yearlyFootnoteLabel.textColor = UIColor.white.withAlphaComponent(0.5)
        yearlyFootnoteLabel.textAlignment = .center
        yearlyFootnoteLabel.numberOfLines = 0
        yearlyFootnoteLabel.isHidden = true
    }

    private func configureStatusLabel() {
        statusLabel.font = .scaled(.footnote, size: 13, weight: .medium)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.textColor = UIColor.white.withAlphaComponent(0.55)
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
    }

    private func updateOffers() {
        let manager = PurchaseManager.shared
        var welcomeBackEnds: Date?
        if case .available(let endsAt) = manager.lapsedOfferState { welcomeBackEnds = endsAt }
        planPicker.configure(offers: manager.offersToPresent, welcomeBackEnds: welcomeBackEnds)
        updateYearlyFootnote(manager.yearlyOffer)
        updatePurchaseButtonTitle()
    }

    private func updateYearlyFootnote(_ yearly: PurchaseOffer?) {
        guard let yearly else {
            yearlyFootnoteLabel.isHidden = true
            return
        }
        yearlyFootnoteLabel.text = PaywallCopy.yearlyFootnote(yearly: yearly)
        yearlyFootnoteLabel.isHidden = false
    }

    private func updatePurchaseButtonTitle() {
        let plan = planPicker.selectedPlan
        purchaseButton.configuration?.attributedTitle = AttributedString(
            PaywallCopy.purchaseTitle(plan: plan, offer: planPicker.selectedOffer),
            attributes: AttributeContainer([.font: UIFont.scaled(.headline, size: 17, weight: .bold)])
        )
        purchaseSublineLabel.text = PaywallCopy.purchaseSubline(plan: plan)
        purchaseButton.accessibilityHint = PaywallCopy.purchaseHint(plan: plan)
        purchaseButton.isEnabled = !isTransacting && planPicker.selectedOffer != nil
    }

    private func updateStatusLine() {
        statusLabel.text = PaywallCopy.statusLine(for: PurchaseManager.shared.state)
        proofCard.setTitle(for: PurchaseManager.shared.state)
    }

    private func showProof(_ proof: PaywallProof) {
        guard proof.hasLibrary, !proof.lines(modelsAvailable: FlaccyModelRegion.modelsAvailable).isEmpty else { return }
        proofCard.render(proof, state: PurchaseManager.shared.state)
        proofCard.isHidden = false
        let animator = UIViewPropertyAnimator(duration: 0.35, curve: .easeOut) {
            self.proofCard.alpha = 1
        }
        animator.startAnimation()
    }

    private func updateControlsForTransactionState() {
        purchaseButton.isEnabled = !isTransacting && planPicker.selectedOffer != nil
        restoreButton.isEnabled = !isTransacting
        planPicker.isUserInteractionEnabled = !isTransacting
        purchaseButton.configuration?.showsActivityIndicator = isTransacting
    }

    private func handlePurchaseTap() {
        guard !isTransacting, let offer = planPicker.selectedOffer else { return }
        impactMedium.impactOccurred()
        isTransacting = true
        Task {
            defer { isTransacting = false }
            do {
                switch try await PurchaseManager.shared.purchase(offer, confirmIn: view.window?.windowScene) {
                case .purchased:
                    finishAfterPurchase()
                case .pending:
                    presentInfoAlert(
                        title: String(localized: "Purchase Pending"),
                        message: String(localized: "Your purchase is awaiting approval. Playback unlocks automatically once it completes.")
                    )
                case .cancelled:
                    offerCheaperPlanIfDue(after: offer)
                }
            } catch {
                MidgarLog.error("Purchase failed: \(error.localizedDescription)", category: .purchases)
                notificationFeedback.notificationOccurred(.error)
                presentInfoAlert(
                    title: String(localized: "Purchase Failed"),
                    message: String(localized: "The purchase couldn't be completed: \(error.localizedDescription)")
                )
            }
        }
    }

    /// Someone who backed out of full-price Lifetime at Apple's sheet sees Yearly selected for them once, with a
    /// line above the button saying what it costs. Nothing pops up: the next tap is theirs, and Lifetime is one
    /// tap back.
    private func offerCheaperPlanIfDue(after offer: PurchaseOffer) {
        let manager = PurchaseManager.shared
        guard let yearly = manager.cheaperPlan(afterCancelling: offer) else { return }
        manager.noteCheaperPlanOffered()
        MidgarLog.info("Cheaper plan offered after a cancelled \(offer.storeProduct.id)", category: .purchases)
        cheaperPlanLabel.text = PaywallCopy.cheaperPlanLine(yearly: yearly)
        planPicker.choose(.yearly)
        UIAccessibility.post(notification: .announcement, argument: cheaperPlanLabel.text)
    }

    #if DEBUG
    /// Runs what a cancel of Lifetime at Apple's sheet runs, for `--paywall-cancel-drill`.
    func drillCancelledLifetime() {
        guard let lifetime = PurchaseManager.shared.lifetimeOfferToPresent else {
            MidgarLog.error("Paywall cancel drill: no Lifetime offer loaded", category: .purchases)
            return
        }
        MidgarLog.info("Paywall cancel drill on \(lifetime.storeProduct.id)", category: .purchases)
        offerCheaperPlanIfDue(after: lifetime)
    }
    #endif

    private func setCheaperPlanLineShown(_ shown: Bool) {
        guard cheaperPlanLabel.isHidden == shown else { return }
        let change = {
            self.cheaperPlanLabel.isHidden = !shown
            self.cheaperPlanLabel.alpha = shown ? 1 : 0
            self.view.layoutIfNeeded()
        }
        if UIAccessibility.isReduceMotionEnabled {
            change()
        } else {
            UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0, animations: change)
        }
    }

    private func handleRestoreTap() {
        guard !isTransacting else { return }
        isTransacting = true
        Task {
            defer { isTransacting = false }
            switch await PurchaseManager.shared.restore() {
            case .restored:
                finishAfterPurchase()
            case .nothingToRestore:
                presentInfoAlert(
                    title: String(localized: "Nothing to Restore"),
                    message: String(localized: "No previous purchase was found for this Apple Account.")
                )
            case .cancelled:
                break
            case .failed:
                notificationFeedback.notificationOccurred(.error)
                presentInfoAlert(
                    title: String(localized: "Restore Failed"),
                    message: String(localized: "Couldn't reach the App Store. Check your connection and try again.")
                )
            }
        }
    }

    /// Celebrates on the hero once the entitlement is active, then closes the sheet when the celebration has been
    /// seen.
    private func finishAfterPurchase() {
        guard !hasCelebrated else { return }
        hasCelebrated = true
        notificationFeedback.notificationOccurred(.success)
        heroView.celebrate()
        Task { [weak self] in
            if let watched = MidgarHeroView.celebrationWorthWatching { try? await Task.sleep(for: watched) }
            self?.closeAfterPurchase()
        }
    }

    /// A lifetime unlock gets the moment it deserves: a thank-you toast over whatever presented the paywall.
    private func closeAfterPurchase() {
        let isLifetime = PurchaseManager.shared.state == .purchased(.lifetime)
        let host = presentingViewController?.view
        let onPurchase = onPurchase
        dismiss(animated: true) {
            onPurchase?()
            guard isLifetime, let host else { return }
            ToastView.show(String(localized: "You own Flaccy. Thank you."), in: host, style: .success)
        }
    }

    private func presentInfoAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }
}

/// The paywall's translucent card chrome, shared by the feature list and the
/// proof card so the two read as one system.
private final class PaywallCardView: UIView {

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.white.withAlphaComponent(
            UIAccessibility.isReduceTransparencyEnabled ? 0.1 : 0.06
        )
        layer.cornerRadius = 22
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        layer.borderColor = UIColor.white.withAlphaComponent(0.08).cgColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func install(_ stack: UIStackView) {
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 20, left: 18, bottom: 20, right: 18)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
}

/// What the person has already set up in Flaccy, as a short list of counted
/// facts — the most honest argument the paywall has. It renders nothing for an
/// empty library and fades in once the counts arrive.
final class PaywallProofCardView: UIView {

    private static let accent = QualityBadgeView.losslessTint

    private let card = PaywallCardView()
    private let titleLabel = UILabel()
    private let linesStack = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.font = .scaled(.subheadline, size: 15, weight: .semibold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityTraits = .header

        linesStack.axis = .vertical
        linesStack.spacing = 10

        let stack = UIStackView(arrangedSubviews: [titleLabel, linesStack])
        stack.axis = .vertical
        stack.spacing = 14
        card.install(stack)

        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setTitle(for state: EntitlementState) {
        titleLabel.text = PaywallCopy.proofTitle(for: state)
    }

    func render(_ proof: PaywallProof, state: EntitlementState) {
        setTitle(for: state)
        linesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for line in proof.lines(modelsAvailable: FlaccyModelRegion.modelsAvailable) {
            linesStack.addArrangedSubview(makeRow(symbolName: Self.symbolName(for: line), text: PaywallCopy.proofLine(line)))
        }
    }

    private func makeRow(symbolName: String, text: String) -> UIView {
        let symbolView = UIImageView(
            image: UIImage(
                systemName: symbolName,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            )
        )
        symbolView.tintColor = Self.accent
        symbolView.contentMode = .center
        symbolView.setContentHuggingPriority(.required, for: .horizontal)
        symbolView.setContentCompressionResistancePriority(.required, for: .horizontal)
        symbolView.translatesAutoresizingMaskIntoConstraints = false
        symbolView.widthAnchor.constraint(equalToConstant: 22).isActive = true

        let label = UILabel()
        label.text = text
        label.font = .scaled(.subheadline, size: 15, weight: .medium)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = UIColor.white.withAlphaComponent(0.88)
        label.numberOfLines = 0

        let row = UIStackView(arrangedSubviews: [symbolView, label])
        row.axis = .horizontal
        row.spacing = 10
        row.alignment = .center
        row.isAccessibilityElement = true
        row.accessibilityLabel = text
        return row
    }

    private static func symbolName(for line: PaywallProof.Line) -> String {
        switch line {
        case .lossless: "waveform"
        case .scrobbled: "dot.radiowaves.left.and.right"
        case .playsCounted: "play.circle"
        case .lyrics: "text.quote"
        case .covers: "photo.on.rectangle.angled"
        case .aiReviewed: "wand.and.stars"
        }
    }
}
