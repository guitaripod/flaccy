import FlaccyCore
import FlaccyEngine
import MidgarCore
import MidgarStage
import UIKit

/// The paywall on the TV: the person's own covers and what Flaccy Pro holds on the left, and on the right the plans, each a
/// button that buys itself.
final class TVPaywallViewController: UIViewController {

    private static let heroWidth: CGFloat = 800
    private static let gap: CGFloat = 80
    private static let legalSpacing: CGFloat = 24
    private static let legalGap: CGFloat = 26

    private let manager: PurchaseManager
    private let backdrop = TVBackdropView()
    private let hero = MidgarHeroView(
        look: PaywallHeroStage.look(palette: TVColor.brand, followsCovers: false)
    )
    private static let words = String(localized: "Own your music.\nForever.")
    private let kicker = UILabel.tv(String(localized: "FLACCY LIFETIME"), font: TVFont.kicker, color: TVColor.secondInk)
    private let headline = UILabel.tv(TVPaywallViewController.words, font: TVFont.hero, lines: 0)
    private let state = UILabel.tv(font: TVFont.body, color: TVColor.secondInk, lines: 3)
    private let cheaper = UILabel.tv(font: TVFont.caption, color: TVColor.accent, lines: 2)
    private let footnote = UILabel.tv(font: TVFont.small, color: TVColor.secondInk, lines: 3)
    private lazy var lifetime = TVPlanCard { [weak self] in self?.buy(.lifetime) }
    private lazy var yearly = TVPlanCard { [weak self] in self?.buy(.yearly) }
    private lazy var monthly = TVPlanCard { [weak self] in self?.buy(.monthly) }
    private lazy var restore = TVButton(String(localized: "Restore Purchases"), symbol: nil, style: .small) { [weak self] in self?.restorePurchases() }
    private lazy var terms = TVButton(String(localized: "Terms of Use"), symbol: nil, style: .small) { [weak self] in
        self?.present(TVLinkViewController(title: String(localized: "Terms of Use"), url: LegalLinks.termsURL), animated: true)
    }
    private lazy var privacy = TVButton(String(localized: "Privacy Policy"), symbol: nil, style: .small) { [weak self] in
        self?.present(TVLinkViewController(title: String(localized: "Privacy Policy"), url: LegalLinks.privacyURL), animated: true)
    }
    private let trouble = TVStatusView()
    private lazy var plans = UIStackView.tv(.vertical, spacing: 14, [lifetime, yearly, monthly])
    private lazy var sale = UIStackView.tv(.vertical, spacing: 14, [kicker, headline, state, plans, trouble, cheaper, footnote])
    private lazy var links = UIStackView.tv(.horizontal, spacing: Self.legalSpacing, alignment: .center, [terms, privacy])
    private lazy var legal = UIStackView.tv(.vertical, spacing: 14, alignment: .leading, [links])
    /// The room the plans had (its width) and the height they took when the headline was last fitted: either changes without the
    /// other, as the room does when the links under the plans take a second line.
    private var fitted = CGSize.zero
    private var offers: [PurchaseOffer] = []
    private var isLoading = true
    private var hasCelebrated = false
    /// What was held when the page opened, so a plan bought from Monthly closes it and the month held already does not.
    private lazy var stateAtOpening = manager.state
    private var leadsToYearly = false
    private var buying: PurchasePlan? {
        didSet {
            lifetime.isBusy = buying == .lifetime
            yearly.isBusy = buying == .yearly
            monthly.isBusy = buying == .monthly
        }
    }
    private var isRestoring = false {
        didSet { restore.isBusy = isRestoring }
    }

    init(manager: PurchaseManager = .shared) {
        self.manager = manager
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        modalTransitionStyle = .crossDissolve
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        MidgarLog.info("Paywall presented (state \(stateAtOpening))", category: .purchases)
        build()
        render()
        for name in [PurchaseManager.stateDidChange, PurchaseManager.entitlementsDidLoad] {
            NotificationCenter.default.addObserver(self, selector: #selector(purchaseStateChanged), name: name, object: nil)
        }
        Task { await lightHero() }
        Task {
            await load()
            manager.notePaywallShown()
        }
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        if !trouble.isHidden { return [trouble] }
        if offers.isEmpty { return [restore] }
        let lowersYearly = offers.contains { $0.plan == .yearly && $0.campaign != nil }
        return [lifetime.isHidden || leadsToYearly || lowersYearly ? yearly : lifetime]
    }

    private func build() {
        view.addSubview(backdrop)
        backdrop.pin(to: view)
        hero.surface = .dark
        headline.accessibilityTraits = .header
        cheaper.isHidden = true
        sale.setCustomSpacing(18, after: headline)
        sale.setCustomSpacing(26, after: state)
        sale.setCustomSpacing(20, after: plans)
        trouble.heightAnchor.constraint(equalToConstant: 380).isActive = true
        let features = UIStackView.tv(.vertical, spacing: 28, PaywallCopy.features.map(Self.row))
        view.add(hero, features, sale, legal)
        NSLayoutConstraint.activate([
            hero.topAnchor.constraint(equalTo: view.topAnchor, constant: 60),
            hero.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: TVMetrics.side),
            hero.widthAnchor.constraint(equalToConstant: Self.heroWidth),
            hero.bottomAnchor.constraint(equalTo: features.topAnchor, constant: -30),
            features.leadingAnchor.constraint(equalTo: hero.leadingAnchor),
            features.widthAnchor.constraint(equalTo: hero.widthAnchor),
            features.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -TVMetrics.top),
            sale.leadingAnchor.constraint(equalTo: hero.trailingAnchor, constant: Self.gap),
            sale.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -TVMetrics.side),
            sale.topAnchor.constraint(greaterThanOrEqualTo: view.topAnchor, constant: TVMetrics.top),
            sale.bottomAnchor.constraint(equalTo: legal.topAnchor, constant: -Self.legalGap),
            legal.leadingAnchor.constraint(equalTo: sale.leadingAnchor),
            legal.trailingAnchor.constraint(lessThanOrEqualTo: sale.trailingAnchor),
            legal.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -TVMetrics.top),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        fitHeadline()
    }

    /// The headline is what gets smaller where a language's words or an offer fill the page. Then it stands on one line, and where that
    /// is not enough the page is crowded: the small line over the headline goes and the state and the prices are set smaller. So what is
    /// sold, what it costs and how it renews are never cut. A label's own shrinking loses the second line in Thai.
    private func fitHeadline() {
        let width = sale.bounds.width
        let room = legal.frame.minY - Self.legalGap - TVMetrics.top
        guard width > 0, fitted != CGSize(width: room, height: height(at: width)) else { return }
        let largest = TVFont.hero
        let twoLines = Self.words
        let oneLine = twoLines.replacingOccurrences(of: "\n", with: " ")
        let looks = [1, 0.9, 0.8, 0.7, 0.6].map { (twoLines, $0, false) } + [(oneLine, 0.6, false), (oneLine, 0.5, false), (oneLine, 0.5, true)]
        for (words, step, isCrowded) in looks {
            headline.text = words
            crowd(isCrowded)
            headline.font = largest.withSize(largest.pointSize * step)
            guard isHeadlineWiderThan(width) || height(at: width) > room else { break }
        }
        fitted = CGSize(width: room, height: height(at: width))
    }

    private func crowd(_ isCrowded: Bool) {
        kicker.isHidden = isCrowded
        state.font = isCrowded ? TVFont.caption : TVFont.body
        for card in [lifetime, yearly, monthly] { card.isCrowded = isCrowded }
    }

    private func height(at width: CGFloat) -> CGFloat {
        sale.systemLayoutSizeFitting(
            CGSize(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        ).height
    }

    /// Whether one of the headline's two sentences would break onto a line more.
    private func isHeadlineWiderThan(_ width: CGFloat) -> Bool {
        guard let text = headline.text, let font = headline.font else { return false }
        return text.components(separatedBy: "\n").contains { ($0 as NSString).size(withAttributes: [.font: font]).width > width }
    }

    /// Restore, the terms and the privacy policy: one line where they fit under the plans with the spinner of Restore, and the two
    /// links on a second line in the languages with longer words, or while Restore asks whether the person has it already.
    private func arrangeLegal() {
        restore.set(PaywallCopy.restoreTitle(for: offers), symbol: nil)
        let spinner: CGFloat = 56
        let room = TVMetrics.room - Self.heroWidth - Self.gap - spinner
        let width = [restore, terms, privacy].reduce(Self.legalSpacing * 2) { $0 + $1.intrinsicContentSize.width }
        let row = width > room ? legal : links
        guard restore.superview !== row else { return }
        row.insertArrangedSubview(restore, at: 0)
    }

    private static func row(_ feature: PaywallFeature) -> UIView {
        let icon = UIImageView(image: UIImage(systemName: feature.symbolName))
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 34, weight: .semibold)
        icon.tintColor = TVColor.accent
        icon.contentMode = .center
        icon.widthAnchor.constraint(equalToConstant: 60).isActive = true
        let title = UILabel.tv(feature.title, font: TVFont.bodyBold)
        let detail = UILabel.tv(feature.detail, font: TVFont.caption, color: TVColor.secondInk, lines: 3)
        let words = UIStackView.tv(.vertical, spacing: 2, [title, detail])
        let row = UIStackView.tv(.horizontal, spacing: 24, alignment: .center, [icon, words])
        row.isAccessibilityElement = true
        row.accessibilityLabel = "\(feature.title). \(feature.detail)"
        return row
    }

    private func load() async {
        isLoading = true
        render()
        await manager.loadOffersIfNeeded()
        await manager.loadLapsedOfferIfNeeded()
        isLoading = false
        render()
        setNeedsFocusUpdate()
    }

    private func render() {
        offers = manager.offersToPresent
        state.text = PaywallCopy.statusLine(for: manager.state)
        arrangeLegal()
        manager.notePlansShown()
        let hasOffers = !offers.isEmpty
        plans.isHidden = !hasOffers
        trouble.isHidden = hasOffers || !manager.state.leavesAPlanToTake
        footnote.text = PaywallCopy.renewalFootnote(for: offers)
        footnote.isHidden = footnote.text == nil
        if !hasOffers { sayTrouble() }
        let life = offers.first { $0.plan == .lifetime }
        let year = offers.first { $0.plan == .yearly }
        let month = offers.first { $0.plan == .monthly }
        lifetime.isHidden = life == nil
        yearly.isHidden = year == nil
        monthly.isHidden = month == nil
        if let life {
            var ends: Date?
            if case .available(let endsAt) = manager.lapsedOfferState { ends = endsAt }
            lifetime.show(
                name: PaywallCopy.lifetimeTitle(for: life), badge: PaywallCopy.lifetimeBadge(for: life), price: life.displayPrice, offer: life,
                caption: PaywallCopy.lifetimeCaption(lifetime: life, yearly: year, welcomeBackEnds: ends),
                hint: PaywallCopy.purchaseHint(plan: .lifetime), leads: true
            )
        }
        if let year {
            yearly.show(
                name: String(localized: "Yearly"), badge: PaywallCopy.yearlyBadge(for: year),
                price: String(localized: "\(year.displayPrice)/yr"), offer: year,
                caption: PaywallCopy.yearlyCaption(for: year), hint: PaywallCopy.purchaseHint(plan: .yearly), leads: false
            )
        }
        if let month {
            monthly.show(
                name: PaywallCopy.monthlyTitle, badge: nil, price: PaywallCopy.monthlyPrice(month), offer: month,
                caption: PaywallCopy.monthlyCaption, hint: PaywallCopy.purchaseHint(plan: .monthly), leads: false
            )
        }
    }

    private func sayTrouble() {
        guard !isLoading else {
            trouble.show(symbol: nil, title: String(localized: "Contacting the App Store…"), body: nil)
            return
        }
        trouble.show(
            symbol: "wifi.exclamationmark", title: String(localized: "The plans didn’t load"),
            body: PurchaseFailure.unreachable.localizedDescription,
            actions: [.init(title: String(localized: "Try Again"), symbol: "arrow.clockwise") { [weak self] in Task { await self?.load() } }]
        )
    }

    /// The person's most played covers on the stage, or Flaccy's own waveform before there are any.
    private func lightHero() async {
        let hand = await PaywallCover.loadHand()
        guard let front = hand.first else {
            hero.show(PaywallHeroStage.waveform)
            return
        }
        hero.look = PaywallHeroStage.look(palette: TVColor.brand, followsCovers: true)
        hero.show(PaywallHeroStage.cards(from: hand))
        backdrop.show(albumTitle: front.albumTitle, artist: front.artist)
    }

    private func buy(_ plan: PurchasePlan) {
        guard buying == nil, !isRestoring, let offer = offers.first(where: { $0.plan == plan }) else { return }
        buying = plan
        hero.pulse()
        Task {
            defer { buying = nil }
            do {
                switch try await manager.purchase(offer, confirmIn: view.window?.windowScene) {
                case .purchased: finish()
                case .pending:
                    say(
                        String(localized: "Purchase Pending"),
                        String(localized: "Your purchase is awaiting approval. Playback unlocks automatically once it completes.")
                    )
                case .cancelled: offerCheaperPlan(after: offer)
                }
            } catch {
                MidgarLog.error("Purchase failed: \(error.localizedDescription)", category: .purchases)
                say(String(localized: "Purchase Failed"), String(localized: "The purchase couldn't be completed: \(error.localizedDescription)"))
            }
        }
    }

    /// Someone who backed out of Lifetime at Apple's sheet finds the focus on Yearly once, with a line that says what it costs.
    private func offerCheaperPlan(after offer: PurchaseOffer) {
        guard let plan = manager.cheaperPlan(afterCancelling: offer) else { return }
        manager.noteCheaperPlanOffered()
        cheaper.text = PaywallCopy.cheaperPlanLine(yearly: plan)
        UIView.animate(withDuration: TVMetrics.Duration.fade) { self.cheaper.isHidden = false }
        leadsToYearly = true
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
        UIAccessibility.post(notification: .announcement, argument: cheaper.text)
    }

    private func restorePurchases() {
        guard buying == nil, !isRestoring else { return }
        isRestoring = true
        Task {
            defer { isRestoring = false }
            switch await manager.restore() {
            case .restored: finish()
            case .nothingToRestore:
                say(String(localized: "Nothing to Restore"), String(localized: "No previous purchase was found for this Apple Account."))
            case .cancelled: break
            case .failed:
                say(String(localized: "Restore Failed"), String(localized: "Couldn't reach the App Store. Check your connection and try again."))
            }
        }
    }

    /// Pro can arrive without a press here: an approval, or a purchase on the person's iPhone. Whatever lies over the page then,
    /// such as the word that the purchase waits, has had its answer and goes first.
    @objc private func purchaseStateChanged() {
        render()
        guard manager.state.isPurchased, manager.state != stateAtOpening, buying == nil, !isRestoring else { return }
        guard let over = presentedViewController else { return finish() }
        over.dismiss(animated: true) { [weak self] in self?.finish() }
    }

    /// Celebrates on the stage, then goes back to where the person was, where the music now plays. Lifetime bought from
    /// Monthly says there that the month still renews.
    private func finish() {
        guard !hasCelebrated else { return }
        hasCelebrated = true
        hero.celebrate()
        let thanks = switch (manager.state, stateAtOpening) {
        case (.purchased(.lifetime), .purchased(.monthly)): PaywallCopy.renewalToTurnOff
        case (.purchased(.lifetime), _): String(localized: "You own Flaccy. Thank you.")
        default: PaywallCopy.statusLine(for: manager.state)
        }
        Task { [weak self] in
            if let watched = MidgarHeroView.celebrationWorthWatching { try? await Task.sleep(for: watched) }
            self?.dismiss(animated: true) {
                TVRouter.shared.toast(thanks, style: .success)
            }
        }
    }

    private func say(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }
}
