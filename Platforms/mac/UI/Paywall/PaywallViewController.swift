import AppKit
import MidgarCommerce
import MidgarCore
import MidgarOffersUI
import MidgarPortal
import MidgarStage
import FlaccyCore
import StoreKit

/// The Flaccy Lifetime paywall, presented as a sheet on the main window: the
/// iOS paywall's visual language over an ambient palette backdrop, with the
/// Apple Watch bullet swapped for the desktop's menu-bar/folder-watch story.
/// The price and the call to action are pinned in a footer under the scroll
/// view so they are above the fold at every size the sheet can take.
final class PaywallViewController: NSViewController {

    private enum Metrics {
        static let width: CGFloat = 460
        static let height: CGFloat = 780
        static let inset: CGFloat = 30
    }

    private static let accent = NSColor(red: 0.45, green: 0.86, blue: 0.92, alpha: 1)

    static let paletteSeed = PaywallHeroStage.paletteSeed

    private let backdrop = AmbientBackdropView()
    private let heroView = MidgarHeroView(
        look: PaywallHeroStage.look(palette: ArtworkPaletteExtractor.fallbackPalette(seed: PaywallViewController.paletteSeed), followsCovers: false)
    )
    private lazy var heroMeter = PaywallHeroMeter { [weak self] energy in self?.heroView.energy = energy }
    private var isFinishing = false

    /// The hero's height, and how far its light reaches past it: the sheet's side margins, its top inset, and
    /// room below to fade before the title.
    private static let heroHeight: CGFloat = 216
    private static let heroBleed = NSEdgeInsets(top: 28, left: 30, bottom: 44, right: 30)
    private let scrollView = NSScrollView()
    private let planPicker = MacPlanPickerView()
    private let proofCard = MacPaywallProofCard()
    private let renewalFootnote = NSTextField(wrappingLabelWithString: "")
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let purchaseButton = NSButton(title: String(localized: "Get Lifetime"), target: nil, action: nil)
    private let purchaseSubline = NSTextField(labelWithString: "")
    private let cheaperPlanLabel = NSTextField(wrappingLabelWithString: "")
    /// Where the paywall was opened from, as the funnel counts it.
    var placement: MidgarSignal.Placement = .paywall

    private let restoreButton = NSButton(title: String(localized: "Restore Purchases"), target: nil, action: nil)
    private let spinner = NSProgressIndicator()

    private var hasCelebrated = false
    /// What was held when the sheet opened, so a plan bought from Monthly closes it and the month held already does not.
    private let stateAtOpening = PurchaseManager.shared.state
    /// Whether a plan was bought on this sheet, and not restored or bought elsewhere.
    private var hasBought = false

    private var isTransacting = false {
        didSet {
            purchaseButton.isEnabled = !isTransacting && purchaseAvailable
            restoreButton.isEnabled = !isTransacting
            planPicker.isEnabled = !isTransacting
            if isTransacting {
                spinner.startAnimation(nil)
            } else {
                spinner.stopAnimation(nil)
            }
        }
    }

    private var purchaseAvailable = false

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        root.translatesAutoresizingMaskIntoConstraints = false
        root.widthAnchor.constraint(equalToConstant: Metrics.width).isActive = true
        root.heightAnchor.constraint(equalToConstant: Metrics.height).isActive = true

        backdrop.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(backdrop)

        let content = buildContent()
        configureScrollView(documentView: content)
        root.addSubview(scrollView)

        let footer = buildFooter()
        root.addSubview(footer)

        let closeButton = NSButton(
            image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: String(localized: "Close")) ?? NSImage(),
            target: self, action: #selector(closeTapped)
        )
        closeButton.isBordered = false
        closeButton.contentTintColor = NSColor.flaccyTertiaryLabel
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(closeButton)

        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: root.topAnchor),
            backdrop.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            backdrop.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: footer.topAnchor),
            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            closeButton.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            closeButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
        ])

        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        backdrop.apply(ArtworkPaletteExtractor.fallbackPalette(seed: Self.paletteSeed), animated: false)
        Task { [weak self] in await self?.lightHero() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(purchaseStateDidChange), name: PurchaseManager.stateDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(purchaseStateDidChange), name: PurchaseManager.entitlementsDidLoad, object: nil
        )
        updateStatusLine()
        updateOffers()
        planPicker.onSelectionChange = { [weak self] plan in
            guard let self else { return }
            self.heroView.pulse()
            self.updatePurchaseButton()
            self.cheaperPlanLabel.isHidden = plan != .yearly || self.cheaperPlanLabel.stringValue.isEmpty
        }
        Task { [weak self] in
            guard let placement = self?.placement else { return }
            let manager = PurchaseManager.shared
            async let proof = manager.loadProof()
            await manager.loadOffersIfNeeded()
            await manager.loadLapsedOfferIfNeeded()
            self?.updateOffers()
            manager.notePaywallShown(placement: placement)
            self?.proofCard.render(await proof, state: manager.state)
        }
        MidgarLog.info("Paywall presented (state \(PurchaseManager.shared.state))", category: .purchases)
    }

    /// Hangs the listener's most played covers on the hero and tints the sheet with the front cover's colours; a
    /// library with no art gets Flaccy's waveform, lit by the paywall's own palette.
    private func lightHero() async {
        let hand = await PaywallCover.loadHand()
        guard let front = hand.first else {
            heroView.show(PaywallHeroStage.waveform)
            return
        }
        heroView.look = PaywallHeroStage.look(palette: ArtworkPaletteExtractor.fallbackPalette(seed: Self.paletteSeed), followsCovers: true)
        heroView.show(PaywallHeroStage.cards(from: hand))
        let image = NSImage(cgImage: front.image, size: NSSize(width: front.image.width, height: front.image.height))
        ArtworkPaletteExtractor.palette(for: image, cacheKey: front.key, fallbackSeed: Self.paletteSeed) { [weak self] palette in
            self?.backdrop.apply(palette, animated: true)
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        heroMeter.start()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        heroMeter.stop()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        MidgarLog.info("PaywallViewController deinit", category: .ui)
    }

    override func cancelOperation(_ sender: Any?) {
        closeTapped()
    }

    /// The document view is pinned to the clip view's width so wrapping labels
    /// measure against the sheet, and the content only ever scrolls vertically.
    private func configureScrollView(documentView: NSView) {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.contentView.drawsBackground = false

        let document = NSView()
        document.translatesAutoresizingMaskIntoConstraints = false
        documentView.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(documentView)
        scrollView.documentView = document
        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.topAnchor.constraint(equalTo: document.topAnchor, constant: 28),
            documentView.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: Metrics.inset),
            documentView.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -Metrics.inset),
            documentView.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -16),
        ])
    }

    private func buildContent() -> NSView {
        let centered = NSParagraphStyle.endingLinesLikeALabel()
        centered.alignment = .center
        let kicker = NSTextField(labelWithString: "")
        kicker.attributedStringValue = NSAttributedString(
            string: String(localized: "FLACCY LIFETIME"),
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .bold),
                .foregroundColor: MacColors.secondaryLabel,
                .kern: 2.2,
                .paragraphStyle: centered,
            ]
        )

        let title = NSTextField(wrappingLabelWithString: String(localized: "Own your music.\nForever."))
        title.font = .systemFont(ofSize: 32, weight: .heavy)
        title.textColor = MacColors.primaryLabel
        title.alignment = .center

        let subhead = NSTextField(wrappingLabelWithString: PaywallCopy.subhead)
        subhead.font = .systemFont(ofSize: 14, weight: .medium)
        subhead.textColor = MacColors.secondaryLabel
        subhead.alignment = .center

        let includedTitle = NSTextField(labelWithString: PaywallCopy.includedTitle)
        includedTitle.font = .systemFont(ofSize: 15, weight: .bold)
        includedTitle.textColor = MacColors.primaryLabel

        let featureCard = buildFeatureCard()

        renewalFootnote.font = .systemFont(ofSize: 11)
        renewalFootnote.textColor = MacColors.secondaryLabel
        renewalFootnote.isHidden = true

        statusLabel.font = .systemFont(ofSize: 11, weight: .medium)
        statusLabel.textColor = MacColors.secondaryLabel

        let privacy = NSButton(title: String(localized: "Privacy Policy"), target: self, action: #selector(openPrivacy))
        privacy.isBordered = false
        privacy.contentTintColor = NSColor.flaccySecondaryLabel
        privacy.font = .systemFont(ofSize: 11)
        let terms = NSButton(title: String(localized: "Terms of Use"), target: self, action: #selector(openTerms))
        terms.isBordered = false
        terms.contentTintColor = NSColor.flaccySecondaryLabel
        terms.font = .systemFont(ofSize: 11)
        let legalRow = NSStackView(views: [privacy, terms])
        legalRow.orientation = .horizontal
        legalRow.spacing = 14

        proofCard.isHidden = true
        proofCard.alphaValue = 0

        #if LEGACY_MAC_HANDOFF
        planPicker.isHidden = true
        #endif
        heroView.surface = .dark
        heroView.bleed = Self.heroBleed
        heroView.translatesAutoresizingMaskIntoConstraints = false
        heroView.heightAnchor.constraint(equalToConstant: Self.heroHeight).isActive = true
        let stack = NSStackView(views: [
            heroView, kicker, title, subhead, planPicker, proofCard, includedTitle, featureCard, renewalFootnote, statusLabel, legalRow,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.setCustomSpacing(10, after: heroView)
        stack.setCustomSpacing(4, after: kicker)
        stack.setCustomSpacing(8, after: title)
        stack.setCustomSpacing(18, after: subhead)
        stack.setCustomSpacing(14, after: planPicker)
        stack.setCustomSpacing(18, after: proofCard)
        stack.setCustomSpacing(8, after: includedTitle)
        stack.setCustomSpacing(12, after: featureCard)
        stack.setCustomSpacing(10, after: renewalFootnote)
        stack.setCustomSpacing(6, after: statusLabel)
        for full in [heroView, kicker, title, subhead, planPicker, proofCard, includedTitle, featureCard, renewalFootnote, statusLabel] {
            full.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return stack
    }

    private func buildFooter() -> NSView {
        purchaseButton.bezelStyle = .rounded
        purchaseButton.controlSize = .extraLarge
        purchaseButton.keyEquivalent = "\r"
        purchaseButton.target = self
        purchaseButton.action = #selector(purchaseTapped)
        purchaseButton.font = .systemFont(ofSize: 15, weight: .bold)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        purchaseSubline.font = .systemFont(ofSize: 11, weight: .medium)
        purchaseSubline.textColor = MacColors.secondaryLabel
        purchaseSubline.alignment = .center

        restoreButton.isBordered = false
        restoreButton.contentTintColor = NSColor.flaccySecondaryLabel
        restoreButton.font = .systemFont(ofSize: 12, weight: .medium)
        restoreButton.target = self
        restoreButton.action = #selector(restoreTapped)

        #if LEGACY_MAC_HANDOFF
        let buyViews: [NSView] = [
            LegacyMoveCardView(
                width: Metrics.width - 2 * Metrics.inset,
                onGetNewApp: { [weak self] in
                    LegacyMacHandoff.openNewApp()
                    self?.closeTapped()
                },
                onNotNow: { [weak self] in self?.closeTapped() }
            ),
        ]
        #else
        cheaperPlanLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        cheaperPlanLabel.textColor = MacColors.primaryLabel
        cheaperPlanLabel.alignment = .center
        cheaperPlanLabel.isHidden = true
        cheaperPlanLabel.setAccessibilityIdentifier("paywall.cheaperPlan")
        cheaperPlanLabel.preferredMaxLayoutWidth = Metrics.width - 2 * Metrics.inset
        let buyViews: [NSView] = [cheaperPlanLabel, buyRow(), purchaseSubline]
        #endif
        let stack = NSStackView(views: buyViews + [restoreButton])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 4
        for full in buyViews {
            full.widthAnchor.constraint(equalToConstant: Metrics.width - 2 * Metrics.inset).isActive = true
        }
        stack.setCustomSpacing(8, after: cheaperPlanLabel)
        if let last = buyViews.last {
            stack.setCustomSpacing(8, after: last)
        }
        stack.edgeInsets = NSEdgeInsets(top: 14, left: Metrics.inset, bottom: 16, right: Metrics.inset)

        let footer = NSView()
        footer.wantsLayer = true
        footer.translatesAutoresizingMaskIntoConstraints = false
        let hairline = NSView()
        hairline.wantsLayer = true
        hairline.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.1).cgColor
        hairline.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(hairline)
        footer.addSubview(stack)
        NSLayoutConstraint.activate([
            hairline.topAnchor.constraint(equalTo: footer.topAnchor),
            hairline.leadingAnchor.constraint(equalTo: footer.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1),
            stack.topAnchor.constraint(equalTo: footer.topAnchor),
            stack.leadingAnchor.constraint(equalTo: footer.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: footer.bottomAnchor),
        ])
        return footer
    }

    /// The button as wide as the plans above it, with the spinner inside its end while Apple is asked, so nothing
    /// beside it moves when a purchase starts.
    private func buyRow() -> NSView {
        let row = NSView()
        for part in [purchaseButton, spinner] {
            part.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(part)
        }
        NSLayoutConstraint.activate([
            purchaseButton.topAnchor.constraint(equalTo: row.topAnchor),
            purchaseButton.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            purchaseButton.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            purchaseButton.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            spinner.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            spinner.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -14),
        ])
        return row
    }

    private func buildFeatureCard() -> NSView {
        let list = NSStackView()
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 12
        list.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        for feature in PaywallCopy.features {
            let row = makeFeatureRow(feature)
            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: list.widthAnchor, constant: -32).isActive = true
        }
        return RecapCard.host(list, cornerRadius: 20)
    }

    private func makeFeatureRow(_ feature: PaywallFeature) -> NSView {
        let tile = NSView()
        tile.wantsLayer = true
        tile.layer?.backgroundColor = Self.accent.withAlphaComponent(0.14).cgColor
        tile.layer?.themedCornerRadius = 9
        tile.layer?.cornerCurve = .continuous
        tile.translatesAutoresizingMaskIntoConstraints = false
        let symbol = NSImageView(image: NSImage(systemSymbolName: feature.symbolName, accessibilityDescription: nil) ?? NSImage())
        symbol.symbolConfiguration = .init(pointSize: 13, weight: .semibold)
        symbol.contentTintColor = Self.accent.withAlphaComponent(0.9)
        symbol.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(symbol)
        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: 32),
            tile.heightAnchor.constraint(equalToConstant: 32),
            symbol.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            symbol.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
        ])

        let titleLabel = NSTextField(labelWithString: feature.title)
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = MacColors.primaryLabel
        titleLabel.wrap(atMost: 2)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let detailLabel = NSTextField(wrappingLabelWithString: feature.detail)
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.textColor = MacColors.secondaryLabel
        let text = NSStackView(views: [titleLabel, detailLabel])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 1

        let row = NSStackView(views: [tile, text])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        return row
    }

    private func updateOffers() {
        let manager = PurchaseManager.shared
        var welcomeBackEnds: Date?
        if case .available(let endsAt) = manager.lapsedOfferState { welcomeBackEnds = endsAt }
        let offers = manager.offersToPresent
        planPicker.configure(offers: offers, welcomeBackEnds: welcomeBackEnds)
        restoreButton.title = PaywallCopy.restoreTitle(for: offers)
        updateRenewalFootnote(for: offers)
        updatePurchaseButton()
        manager.notePlansShown()
    }

    private func updateRenewalFootnote(for offers: [PurchaseOffer]) {
        let words = PurchaseManager.shared.state.leavesAPlanToTake ? PaywallCopy.renewalFootnote(for: offers) : nil
        renewalFootnote.stringValue = words ?? ""
        renewalFootnote.isHidden = words == nil
    }

    private func updatePurchaseButton() {
        let offer = planPicker.selectedOffer
        let plan = planPicker.selectedPlan
        purchaseAvailable = offer != nil
        purchaseButton.title = PaywallCopy.purchaseTitle(plan: plan, offer: offer)
        purchaseSubline.stringValue = PaywallCopy.purchaseSubline(plan: plan)
        purchaseButton.setAccessibilityHelp(PaywallCopy.purchaseHint(plan: plan))
        purchaseButton.isEnabled = purchaseAvailable && !isTransacting
    }

    private func updateStatusLine() {
        statusLabel.stringValue = PaywallCopy.statusLine(for: PurchaseManager.shared.state)
    }

    @objc private func purchaseStateDidChange() {
        updateStatusLine()
        updateOffers()
        let state = PurchaseManager.shared.state
        proofCard.retitle(for: state)
        if state.isPurchased, state != stateAtOpening, !isTransacting {
            finishOwned()
        }
    }

    /// The moment the entitlement lands: the hero celebrates, and the sheet closes once that has been seen.
    private func finishOwned() {
        guard !isFinishing else { return }
        isFinishing = true
        heroView.celebrate()
        Task { [weak self] in
            if let watched = MidgarHeroView.celebrationWorthWatching { try? await Task.sleep(for: watched) }
            self?.closeOwned()
        }
    }

    /// The sheet goes away first, then the thank-you toast lands on the window underneath it. Lifetime bought from Monthly
    /// says instead that the month still renews, with the way to turn it off. A purchase that came with passes shows them
    /// next.
    private func closeOwned() {
        let parent = view.window?.sheetParent
        let isLifetime = PurchaseManager.shared.state == .purchased(.lifetime)
        let hasBought = hasBought
        closeTapped()
        if isLifetime, stateAtOpening == .purchased(.monthly), let parent {
            SubscriptionDoor.sayRenewalGoesOn(in: parent)
            return
        }
        if hasBought { Task { await MidgarPassDoor.presentAfterPurchase(from: parent?.contentViewController) } }
        guard isLifetime, !hasCelebrated else { return }
        hasCelebrated = true
        MacToast.show(String(localized: "You own Flaccy. Thank you."), style: .success, in: parent)
    }

    @objc private func purchaseTapped() {
        guard !isTransacting, let offer = planPicker.selectedOffer else { return }
        isTransacting = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.isTransacting = false }
            do {
                switch try await PurchaseManager.shared.purchase(offer, confirmIn: self.view.window) {
                case .purchased:
                    self.hasBought = true
                    self.finishOwned()
                case .pending:
                    self.presentInfoAlert(
                        title: String(localized: "Purchase Pending"),
                        message: String(localized: "Your purchase is awaiting approval. Playback unlocks automatically once it completes.")
                    )
                case .cancelled:
                    self.offerCheaperPlanIfDue(after: offer)
                }
            } catch {
                MidgarLog.error("Purchase failed: \(error.localizedDescription)", category: .purchases)
                self.presentInfoAlert(
                    title: String(localized: "Purchase Failed"),
                    message: String(localized: "The purchase couldn't be completed: \(error.localizedDescription)")
                )
            }
        }
    }

    /// Someone who backed out of full-price Lifetime at Apple's sheet sees Yearly selected for them once, with a
    /// line above the button saying what it costs. Nothing opens on its own: the next click is theirs.
    private func offerCheaperPlanIfDue(after offer: PurchaseOffer) {
        let manager = PurchaseManager.shared
        guard let yearly = manager.cheaperPlan(afterCancelling: offer) else { return }
        manager.noteCheaperPlanOffered()
        MidgarLog.info("Cheaper plan offered after a cancelled \(offer.storeProduct.id)", category: .purchases)
        cheaperPlanLabel.stringValue = PaywallCopy.cheaperPlanLine(yearly: yearly)
        planPicker.choose(.yearly)
        NSAccessibility.post(
            element: cheaperPlanLabel,
            notification: .announcementRequested,
            userInfo: [.announcement: cheaperPlanLabel.stringValue, .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )
    }

    #if DEBUG
    /// Runs what a cancel of Lifetime at Apple's sheet runs, for `--paywall-cancel-drill` beside `--shot-paywall`.
    func drillCancelledLifetime() {
        guard let lifetime = PurchaseManager.shared.lifetimeOfferToPresent else {
            MidgarLog.error("Paywall cancel drill: no Lifetime offer loaded", category: .purchases)
            return
        }
        MidgarLog.info("Paywall cancel drill on \(lifetime.storeProduct.id)", category: .purchases)
        offerCheaperPlanIfDue(after: lifetime)
    }
    #endif

    @objc private func restoreTapped() {
        guard !isTransacting else { return }
        isTransacting = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.isTransacting = false }
            switch await PurchaseManager.shared.restore() {
            case .restored:
                if PurchaseManager.shared.state == .purchased(.lifetime) {
                    self.finishOwned()
                } else {
                    let parent = self.view.window?.sheetParent
                    self.closeTapped()
                    MacToast.show(String(localized: "Purchase restored"), style: .success, in: parent)
                }
            case .nothingToRestore:
                self.presentInfoAlert(
                    title: String(localized: "Nothing to Restore"),
                    message: String(localized: "No previous purchase was found for this Apple Account.")
                )
            case .cancelled:
                break
            case .failed:
                self.presentInfoAlert(
                    title: String(localized: "Restore Failed"),
                    message: String(localized: "Couldn't reach the App Store. Check your connection and try again.")
                )
            }
        }
    }

    private func presentInfoAlert(title: String, message: String) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "OK"))
        alert.beginSheetModal(for: window)
    }

    @objc private func closeTapped() {
        if let presenting = presentingViewController {
            presenting.dismiss(self)
        } else {
            dismiss(nil)
        }
    }

    @objc private func openPrivacy() {
        NSWorkspace.shared.open(URL(string: "https://mako.midgarcorp.cc/privacy/flaccy")!)
    }

    @objc private func openTerms() {
        NSWorkspace.shared.open(URL(string: "https://mako.midgarcorp.cc/terms/flaccy")!)
    }
}

/// The selectable plan rows, lifetime first and preselected, mirroring the iOS
/// `PlanPickerView`: a radio glyph, the plan's name, badge and caption, and the
/// store's localized price. The lifetime row becomes the welcome-back card
/// whenever the offer it is handed says so, and a plan that a campaign sells for
/// less opens selected, until the person picks for themselves. Monthly comes
/// last, and has no row for someone who already pays by the month.
final class MacPlanPickerView: NSView {

    private(set) var selectedPlan: PurchasePlan = .lifetime
    var onSelectionChange: ((PurchasePlan) -> Void)?

    var isEnabled = true {
        didSet { cards.values.forEach { $0.isEnabled = isEnabled } }
    }

    private var offers: [PurchaseOffer] = []
    private var hasChosen = false
    private var cards: [PurchasePlan: MacPlanCard] = [:]

    var selectedOffer: PurchaseOffer? {
        offers.first { $0.plan == selectedPlan }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        for plan in [PurchasePlan.lifetime, .yearly, .monthly] {
            let card = MacPlanCard(plan: plan) { [weak self] in self?.select(plan) }
            cards[plan] = card
            stack.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        configure(offers: [], welcomeBackEnds: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(offers: [PurchaseOffer], welcomeBackEnds: Date?) {
        self.offers = offers
        if !hasChosen, let offered = offers.first(where: { $0.campaign != nil }) { selectedPlan = offered.plan }
        let lifetime = offers.first { $0.plan == .lifetime }
        let yearly = offers.first { $0.plan == .yearly }
        cards[.lifetime]?.render(
            offer: lifetime,
            caption: PaywallCopy.lifetimeCaption(lifetime: lifetime, yearly: yearly, welcomeBackEnds: welcomeBackEnds)
        )
        cards[.yearly]?.render(offer: yearly, caption: PaywallCopy.yearlyCaption(for: yearly))
        let monthly = offers.first { $0.plan == .monthly }
        cards[.monthly]?.render(offer: monthly, caption: PaywallCopy.monthlyCaption)
        cards[.monthly]?.isHidden = monthly == nil && !offers.isEmpty
        for (plan, card) in cards {
            card.isSelectedPlan = plan == selectedPlan
        }
    }

    /// Selects a plan for the person, as the paywall's suggestion after a cancel, even while the purchase that was
    /// just cancelled still holds the controls.
    func choose(_ plan: PurchasePlan) {
        hasChosen = true
        guard plan != selectedPlan, offers.contains(where: { $0.plan == plan }) else { return }
        apply(plan)
    }

    private func select(_ plan: PurchasePlan) {
        guard isEnabled else { return }
        hasChosen = true
        guard plan != selectedPlan else { return }
        apply(plan)
    }

    private func apply(_ plan: PurchasePlan) {
        selectedPlan = plan
        for (candidate, card) in cards {
            card.isSelectedPlan = candidate == plan
        }
        onSelectionChange?(plan)
    }
}

private final class MacPlanCard: NSControl {

    private static let accent = NSColor(red: 0.45, green: 0.86, blue: 0.92, alpha: 1)

    private let plan: PurchasePlan
    private let onSelect: () -> Void
    private let radio = NSImageView()
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let captionLabel = NSTextField(wrappingLabelWithString: "")
    private let priceLabel = NSTextField(labelWithString: "")
    private let regularPriceLabel = NSTextField(labelWithString: "")
    private let badge = MacPlanBadge(fill: accent)

    var isSelectedPlan = false {
        didSet { applySelection() }
    }

    init(plan: PurchasePlan, onSelect: @escaping () -> Void) {
        self.plan = plan
        self.onSelect = onSelect
        super.init(frame: .zero)
        wantsLayer = true
        layer?.themedCornerRadius = 14
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1.5
        speak(as: .radioButton, "")

        radio.symbolConfiguration = .init(pointSize: 18, weight: .semibold)
        radio.translatesAutoresizingMaskIntoConstraints = false
        radio.widthAnchor.constraint(equalToConstant: 22).isActive = true

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = MacColors.primaryLabel
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        captionLabel.font = .systemFont(ofSize: 11)
        captionLabel.textColor = MacColors.secondaryLabel

        let titleRow = NSStackView(views: [titleLabel, badge])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 8
        let text = NSStackView(views: [titleRow, captionLabel])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 1

        priceLabel.font = .systemFont(ofSize: 13, weight: .bold)
        priceLabel.textColor = MacColors.primaryLabel
        priceLabel.alignment = .trailing
        regularPriceLabel.isHidden = true
        for label in [regularPriceLabel, priceLabel] {
            label.setContentHuggingPriority(.required, for: .horizontal)
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        let prices = NSStackView(views: [regularPriceLabel, priceLabel])
        prices.orientation = .vertical
        prices.alignment = .trailing
        prices.spacing = 1

        let row = NSStackView(views: [radio, text, NSView(), prices])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 14)
        row.keepInsetsAcross()
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        text.widthAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true

        switch plan {
        case .monthly:
            titleLabel.stringValue = PaywallCopy.monthlyTitle
        case .yearly:
            titleLabel.stringValue = String(localized: "Yearly")
        case .lifetime:
            titleLabel.stringValue = String(localized: "Lifetime")
        }
        render(offer: nil, caption: "")
        applySelection()
        addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(clicked)))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func render(offer: PurchaseOffer?, caption: String) {
        captionLabel.stringValue = caption
        switch plan {
        case .monthly:
            badge.text = nil
            priceLabel.stringValue = offer.map(PaywallCopy.monthlyPrice) ?? "—"
        case .yearly:
            badge.text = PaywallCopy.yearlyBadge(for: offer)
            priceLabel.stringValue = offer.map { String(localized: "\($0.displayPrice)/yr") } ?? "—"
        case .lifetime:
            titleLabel.stringValue = PaywallCopy.lifetimeTitle(for: offer)
            badge.text = PaywallCopy.lifetimeBadge(for: offer)
            priceLabel.stringValue = offer?.displayPrice ?? "—"
        }
        let struck = PaywallCopy.struckPrice(for: offer)
        regularPriceLabel.isHidden = struck == nil
        regularPriceLabel.attributedStringValue = NSAttributedString(string: struck ?? "", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: MacColors.secondaryLabel,
            .strikethroughStyle: NSUnderlineStyle.single.rawValue,
        ])
        let spoken = [titleLabel.stringValue, badge.text, priceLabel.stringValue, offer?.campaign?.spokenRegularPrice, captionLabel.stringValue]
        setAccessibilityLabel(spoken.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
    }

    private func applySelection() {
        radio.image = NSImage(
            systemSymbolName: isSelectedPlan ? "checkmark.circle.fill" : "circle",
            accessibilityDescription: nil
        )
        radio.contentTintColor = isSelectedPlan ? Self.accent : NSColor.flaccyTertiaryLabel
        layer?.backgroundColor = (isSelectedPlan
            ? Self.accent.withAlphaComponent(0.14)
            : NSColor.white.withAlphaComponent(0.06)).cgColor
        layer?.borderColor = (isSelectedPlan ? Self.accent : NSColor.white.withAlphaComponent(0.1)).cgColor
        setAccessibilityValue(isSelectedPlan ? 1 : 0)
    }

    @objc private func clicked() {
        guard isEnabled else { return }
        onSelect()
    }

    override func accessibilityPerformPress() -> Bool {
        press { [weak self] in self?.clicked() }
    }
}

/// The filled pill beside a plan's name, as wide as its words and the same distance around them on every side.
private final class MacPlanBadge: NSView {

    private let label = NSTextField(labelWithString: "")

    var text: String? {
        didSet {
            label.stringValue = text ?? ""
            isHidden = text == nil
        }
    }

    init(fill: NSColor) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = fill.cgColor
        layer?.themedCornerRadius = 7
        layer?.cornerCurve = .continuous
        label.font = .systemFont(ofSize: 9, weight: .bold)
        label.textColor = .black
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// What the reader has already set up, on the paywall above the feature list:
/// up to three live counts from the library, faded in once they arrive and
/// never rendered for an empty library.
final class MacPaywallProofCard: NSView {

    private static let accent = NSColor(red: 0.45, green: 0.86, blue: 0.92, alpha: 1)

    private let titleLabel = NSTextField(labelWithString: "")
    private let lines = NSStackView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = MacColors.primaryLabel
        lines.orientation = .vertical
        lines.alignment = .leading
        lines.spacing = 6
        let stack = NSStackView(views: [titleLabel, lines])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        let card = RecapCard.host(stack, cornerRadius: 20)
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.widthAnchor.constraint(equalTo: card.widthAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func render(_ proof: PaywallProof, state: EntitlementState) {
        let rendered = proof.lines(modelsAvailable: FlaccyModelRegion.modelsAvailable)
        guard proof.hasLibrary, !rendered.isEmpty else {
            isHidden = true
            return
        }
        retitle(for: state)
        lines.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for line in rendered {
            lines.addArrangedSubview(makeRow(PaywallCopy.proofLine(line)))
        }
        guard isHidden else { return }
        isHidden = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.35
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
    }

    func retitle(for state: EntitlementState) {
        titleLabel.stringValue = PaywallCopy.proofTitle(for: state)
    }

    private func makeRow(_ text: String) -> NSView {
        let check = NSImageView(image: NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil) ?? NSImage())
        check.symbolConfiguration = .init(pointSize: 12, weight: .semibold)
        check.contentTintColor = Self.accent
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 12)
        label.textColor = MacColors.secondaryLabel
        let row = NSStackView(views: [check, label])
        row.orientation = .horizontal
        row.alignment = .firstBaseline
        row.spacing = 8
        return row
    }
}
