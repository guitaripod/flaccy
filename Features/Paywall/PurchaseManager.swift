import Foundation
import MidgarCommerce
import MidgarCore
import MidgarOffers
import MidgarOffersUI
import Security
#if os(macOS)
import AppKit
#else
import UIKit
#endif

nonisolated enum PurchasePlan: String, Equatable, Hashable, Sendable {
    case monthly
    case yearly
    case lifetime
}

nonisolated enum EntitlementState: Equatable, Hashable {
    /// Nothing of the person's own has played yet, so the trial is not counting.
    case trialNotStarted
    case trial(daysRemaining: Int)
    case expired
    /// The trial ran out a month or more ago, or had already run out when
    /// Flaccy 2 first opened here, and the one second look has not been
    /// spent: playback and AI are open again, and seven more free days start
    /// at the next play of the person's own music.
    case secondLookReady
    case purchased(PurchasePlan)

    var isPurchased: Bool {
        if case .purchased = self { return true }
        return false
    }

    /// Whether a plan is left worth taking: nothing is bought yet, or Pro is paid by the month, from which Yearly and
    /// Lifetime are both ways on.
    var leavesAPlanToTake: Bool { !isPurchased || self == .purchased(.monthly) }

    /// Whether what is held renews, which only the App Store's own page can change.
    var isSubscription: Bool { self == .purchased(.monthly) || self == .purchased(.yearly) }
}

/// One buyable plan as the paywall renders it: the App Store product with its
/// localized price. A welcome-back offer is the lifetime plan sold as its own
/// product, and carries the regular price only when that comparison is honest —
/// same currency, and actually lower. A campaign's offer is any plan sold as a
/// product of the campaign's own (`PlanCampaign`).
struct PurchaseOffer: Equatable {
    let plan: PurchasePlan
    let storeProduct: StoreProduct
    var isWelcomeBack = false
    var regularPrice: String? = nil
    var campaign: MidgarPlanOffer? = nil

    /// Whether the plan costs less than it regularly does.
    var isDiscounted: Bool { isWelcomeBack || campaign != nil }

    var displayPrice: String { storeProduct.displayPrice }

    /// The regular price where it may be called the usual one: not in the weeks after it went up, when hardly anybody
    /// has been asked for it yet.
    func usualPrice(on day: Date = Date()) -> String? {
        day >= FlaccyProducts.lifetimePriceIsUsualFrom ? regularPrice : nil
    }

    static func == (lhs: PurchaseOffer, rhs: PurchaseOffer) -> Bool {
        lhs.plan == rhs.plan
            && lhs.isWelcomeBack == rhs.isWelcomeBack
            && lhs.storeProduct.id == rhs.storeProduct.id
            && lhs.campaign == rhs.campaign
    }
}

#if os(macOS)
typealias PurchaseAnchor = NSWindow
#else
typealias PurchaseAnchor = UIScene
#endif

/// Entitlement source of truth for the Apple clients, backed by `MidgarStore`.
///
/// MidgarStore buys, verifies and finishes on StoreKit 2 and reports every
/// transaction to the Midgar ledger. The seven-day
/// trial stays local because it starts before any purchase exists and must
/// survive a reinstall, which the Keychain gives us for free; it starts at the
/// first play of the person's own music, not at install. The monthly and yearly
/// subscriptions and the lifetime unlock all grant `pro`, so one boolean
/// answers "may this person play music". Everything the runway needs — which
/// day it is, whether the banner is due, whether the welcome-back window is
/// open — derives from the one stored start date through `TrialRunway`, so the
/// clients never do their own arithmetic. A second look is a second add-only
/// date beside it: once stamped, the runway counts from that date instead. A
/// third add-only date, the first launch of Flaccy 2 on the device, decides
/// whether that look waits its month or is there at once.
final class PurchaseManager {

    static let shared = PurchaseManager(store: FlaccyMidgar.shared.store)

    static let stateDidChange = Notification.Name("PurchaseStateDidChange")
    static let paywallRequired = Notification.Name("PaywallRequired")
    static let entitlementsDidLoad = Notification.Name("PurchaseEntitlementsDidLoad")
    static let secondLookDidStart = Notification.Name("PurchaseSecondLookDidStart")

    static let trialLengthDays = TrialRunway.lengthDays

    private(set) var state: EntitlementState = .trialNotStarted
    private(set) var offers: [PurchaseOffer] = []
    /// The date the runway counts from: the second look's start once it has
    /// one, the first trial's until then.
    private(set) var trialStart = Date()
    private(set) var trialHasStarted = false
    private var trialStartIsUnreadable = false
    private var firstTrialStart = Date()
    private(set) var secondLookStart: Date?
    private var editionTwoOpened: Date?
    private var editionTwoOpenedIsSettled = false
    private var secondLookPlayIsWaiting = false
    private var secondLookStampFailed = false
    private(set) var hasLoadedEntitlements = false
    /// Whether a subscription will be charged for again though Lifetime is owned, as after Lifetime was bought from
    /// Monthly. The App Store never stops a renewal by itself, so the app says so wherever the plan is shown.
    private(set) var renewsBesideLifetime = false
    private var welcomeProductSeenThisSession = false
    private var welcomeProduct: StoreProduct?
    private var runwayPromptShownCached = false

    private var storeEventsTask: Task<Void, Never>?
    private var campaignTask: Task<Void, Never>?

    private static let welcomeProductSeenKey = "flaccy.lapsedOfferingSeen"
    private static let cheaperPlanOfferedKey = "flaccy.paywall.cheaperPlanOffered"
    private var cheaperPlanOfferedThisSession = false

    #if DEBUG
    private var trialDayOverrideActive = false
    #endif

    /// True only under the DEBUG `--trial-day` flag, when the clock is a fiction
    /// and nothing durable — Keychain stamps, real notifications — may follow from it.
    var trialClockIsOverridden: Bool {
        #if DEBUG
        trialDayOverrideActive
        #else
        false
        #endif
    }

    /// True under the DEBUG `--unpaid` flag beside `--trial-day`: a purchase
    /// the store reports is set aside in memory, so the runway can be walked
    /// on a device whose Apple Account owns Flaccy. The clock it then follows
    /// is already a fiction, so nothing durable comes of it.
    private var purchaseIsSetAside: Bool {
        #if DEBUG
        trialDayOverrideActive && CommandLine.arguments.contains("--unpaid")
        #else
        false
        #endif
    }

    /// Whether the App Store last returned the welcome-back product cheaper than
    /// Lifetime, remembered across launches so an offline consent or foreground
    /// still schedules the welcome-back reminder, and forgotten once a fetch
    /// finds it no cheaper. A welcome-back price that is switched off exists for
    /// nobody, so no reminder promises it either.
    var lapsedOfferExists: Bool {
        guard !campaign.welcomeBackIsOff else { return false }
        return welcomeProductSeenThisSession || UserDefaults.standard.bool(forKey: Self.welcomeProductSeenKey)
    }

    /// The welcome-back lifetime plan, built at read time so "Usually <regular>"
    /// reflects the regular price whenever it has loaded, not whenever the
    /// welcome-back product happened to arrive. It is only an offer while it
    /// costs less than Lifetime, so a welcome-back product held at the regular
    /// price is never presented as a welcome-back price.
    var lapsedLifetimeOffer: PurchaseOffer? {
        guard !campaign.welcomeBackIsOff, let welcomeProduct,
              let regularPrice = Self.regularPrice(against: lifetimeOffer?.storeProduct, welcome: welcomeProduct)
        else { return nil }
        return PurchaseOffer(
            plan: .lifetime,
            storeProduct: welcomeProduct,
            isWelcomeBack: true,
            regularPrice: regularPrice
        )
    }

    /// The purchase engine, absent in a test host or a screenshot seed.
    private let store: MidgarStore?
    private let campaign: PlanCampaign
    private let dates: any TrialDateStoring
    private let now: () -> Date

    init(
        store: MidgarStore?, campaign: PlanCampaign? = nil, dates: any TrialDateStoring = KeychainTrialDates(),
        now: @escaping () -> Date = { Date() }
    ) {
        self.store = store
        self.campaign = campaign ?? PlanCampaign(store: store)
        self.dates = dates
        self.now = now
    }

    /// An `expired` state derived before the entitlements have loaded is only
    /// the local trial clock talking, and the answer arrives within a second
    /// for someone who already paid, so playback is never refused on it.
    var allowsPlayback: Bool {
        state != .expired || !hasLoadedEntitlements
    }

    var yearlyOffer: PurchaseOffer? { offers.first { $0.plan == .yearly } }
    var monthlyOffer: PurchaseOffer? { offers.first { $0.plan == .monthly } }
    var lifetimeOffer: PurchaseOffer? { offers.first { $0.plan == .lifetime } }

    var runwayPhase: TrialRunway.Phase {
        TrialRunway.phase(start: trialStart, now: now())
    }

    /// Whether the runway in progress is the second look, not the first trial.
    var isSecondLook: Bool { secondLookStart != nil }

    /// The first trial opens the welcome-back window only once it has expired;
    /// a second look carries the price from its first free day.
    var lapsedOfferState: TrialRunway.LapsedOffer {
        guard hasLoadedEntitlements, !state.isPurchased else { return .notYet }
        if let secondLookStart {
            return TrialRunway.secondLookOffer(secondLookStart: secondLookStart, now: now())
        }
        guard state == .expired else { return .notYet }
        return TrialRunway.lapsedOffer(start: trialStart, now: now())
    }

    /// Lifetime at the lowest price this person may have it for. The
    /// welcome-back price wins a tie with a campaign, since it was there first.
    var lifetimeOfferToPresent: PurchaseOffer? {
        guard state.leavesAPlanToTake else { return nil }
        var welcomeBack: PurchaseOffer?
        if case .available = lapsedOfferState { welcomeBack = lapsedLifetimeOffer }
        return [welcomeBack, campaignOffer(for: .lifetime), lifetimeOffer]
            .compactMap { $0 }
            .min { $0.storeProduct.price < $1.storeProduct.price }
    }

    var yearlyOfferToPresent: PurchaseOffer? {
        campaignOffer(for: .yearly) ?? yearlyOffer
    }

    /// The month is the way in, so whoever already pays by it is only shown the ways on.
    var monthlyOfferToPresent: PurchaseOffer? {
        state.isPurchased ? nil : monthlyOffer
    }

    var offersToPresent: [PurchaseOffer] {
        [lifetimeOfferToPresent, yearlyOfferToPresent, monthlyOfferToPresent].compactMap { $0 }
    }

    private func campaignOffer(for plan: PurchasePlan) -> PurchaseOffer? {
        guard let offer = campaign.offer, offer.plan == plan, state.leavesAPlanToTake else { return nil }
        return offer
    }

    /// Whether an offer may speak first, at the top of Home and on the sidebar's
    /// stage. Free days that wait for the person's own music come before
    /// anything there is to buy.
    var welcomesOffers: Bool {
        hasLoadedEntitlements && !state.isPurchased && PaywallCopy.waitingLine(for: state) == nil
    }

    /// Yearly, offered once to someone who just backed out of full-price Lifetime at Apple's sheet
    /// (`PaywallPricing.offersYearlyAfterCancel`), or nil.
    func cheaperPlan(afterCancelling offer: PurchaseOffer) -> PurchaseOffer? {
        let alreadyOffered = cheaperPlanOfferedThisSession || UserDefaults.standard.bool(forKey: Self.cheaperPlanOfferedKey)
        let offers = PaywallPricing.offersYearlyAfterCancel(
            cancelledLifetime: offer.plan == .lifetime,
            isDiscounted: offer.isDiscounted,
            cancelledPrice: offer.storeProduct.price,
            yearlyPrice: yearlyOfferToPresent?.storeProduct.price,
            alreadyOffered: alreadyOffered,
            ownsPro: state.isPurchased
        )
        return offers ? yearlyOfferToPresent : nil
    }

    /// Records that Yearly was offered after a cancel, so it never is again on this install. A `--trial-day` run
    /// keeps it to the session, so walking the paywall on a device spends nothing the real install would need.
    func noteCheaperPlanOffered() {
        cheaperPlanOfferedThisSession = true
        guard !trialClockIsOverridden else { return }
        UserDefaults.standard.set(true, forKey: Self.cheaperPlanOfferedKey)
        FunnelSignals.shared.noteCheaperPlanOffered()
    }

    /// The phase is checked before the Keychain is, and the add-only stamp is
    /// remembered once read true, so an activation edge on day one costs nothing.
    var runwayBannerIsDue: Bool {
        guard hasLoadedEntitlements, case .trial = state else { return false }
        guard case .trial(let daysRemaining) = runwayPhase,
              daysRemaining <= TrialRunway.runwayBannerAtDaysRemaining
        else { return false }
        return !runwayPromptHasBeenShown
    }

    private var runwayPromptHasBeenShown: Bool {
        if runwayPromptShownCached { return true }
        runwayPromptShownCached = dates.date(for: .runwayPromptShown) != nil
        return runwayPromptShownCached
    }

    /// Never during a second look, which sends no reminders of its own: the
    /// consent names the first trial's dates.
    var reminderOptInIsDue: Bool {
        guard hasLoadedEntitlements, case .trial = state, !isSecondLook,
              !TrialReminderScheduler.shared.hasBeenAsked
        else { return false }
        return TrialRunway.consentWindowIsOpen(phase: runwayPhase)
    }

    func start() {
        readTrialStartIfNeeded()
        #if DEBUG
        applyTrialDayOverride()
        #endif
        noteEditionTwoOpenedIfNeeded()
        setState(trialState())
        FunnelSignals.shared.observeLibrary()
        listenForStoreEvents()
        followCampaigns()
        Task {
            await refresh()
            await TrialReminderScheduler.shared.refresh()
        }
        Task { await store?.reportPurchaseHistory() }
    }

    /// The trial starts at the first play of the person's own music, never at
    /// install, so a launch only ever reads the stored start. A launch before
    /// first unlock cannot read it (errSecInteractionNotAllowed), so the read is
    /// retried at every later chance and the state re-derived from it.
    private func readTrialStartIfNeeded() {
        guard !trialHasStarted else { return }
        switch dates.lookup(.trialStart) {
        case .found(let start):
            guard readSecondLookStart() else { return }
            firstTrialStart = start
            trialStart = TrialRunway.runwayStart(trialStart: start, secondLookStart: secondLookStart)
            trialHasStarted = true
            trialStartIsUnreadable = false
        case .absent:
            trialStartIsUnreadable = false
        case .unreadable(let status):
            trialStartIsUnreadable = true
            MidgarLog.notice("Trial start not readable from the Keychain yet (status \(status)); will retry", category: .purchases)
        }
    }

    /// False while the Keychain refuses the read, so a second look that has
    /// already been spent is never mistaken for one still waiting.
    private func readSecondLookStart() -> Bool {
        switch dates.lookup(.secondLookStart) {
        case .found(let start):
            secondLookStart = start
            return true
        case .absent:
            secondLookStart = nil
            return true
        case .unreadable(let status):
            trialStartIsUnreadable = true
            MidgarLog.notice("Second look start not readable from the Keychain yet (status \(status)); will retry", category: .purchases)
            return false
        }
    }

    /// Notes the first launch of Flaccy 2 on this device, add-only like every
    /// trial date and kept where a reinstall cannot renew it. A trial that had
    /// already run out by that date gets its second look at once
    /// (`TrialRunway.secondLookOpens`); every other trial waits its month. A
    /// Keychain that refuses the read is asked again at every later chance and
    /// the month's wait applies until it answers; a date that cannot be
    /// written is tried again at the next launch, not at every refresh. Under
    /// `--trial-day` the date lives in memory only.
    private func noteEditionTwoOpenedIfNeeded() {
        guard !editionTwoOpenedIsSettled, !trialClockIsOverridden else { return }
        switch dates.lookup(.editionTwoOpened) {
        case .found(let opened):
            editionTwoOpened = opened
        case .absent:
            dates.stampIfAbsent(now(), for: .editionTwoOpened)
            editionTwoOpened = dates.date(for: .editionTwoOpened)
            if editionTwoOpened == nil {
                MidgarLog.error("Flaccy 2's first launch not noted: its date did not reach the Keychain", category: .purchases)
            } else {
                MidgarLog.info("Flaccy 2 opened on this device for the first time", category: .purchases)
            }
        case .unreadable(let status):
            MidgarLog.notice("Flaccy 2's first launch not readable from the Keychain yet (status \(status)); will retry", category: .purchases)
            return
        }
        editionTwoOpenedIsSettled = true
    }

    /// Starts the trial the first time the person's own music plays — not at
    /// install, and not for the sample album — so the days it takes to get a
    /// library onto the device are never spent from it. The stamp is add-only
    /// like every trial date, so it can never move once written, and it is
    /// written even after a purchase so a lapsed subscription still has a start.
    func noteTrackStarted(_ track: Track) {
        if !trialClockIsOverridden, !SampleMusicService.isSample(track.fileURL) {
            FlaccyLifestream.playedOwnMusic()
        }
        guard !trialHasStarted, !trialClockIsOverridden else { return }
        guard !SampleMusicService.isSample(track.fileURL) else {
            FunnelSignals.shared.noteSamplePlayed()
            return
        }
        guard case .absent = dates.lookup(.trialStart) else {
            refreshTrialPhase()
            return
        }
        dates.stampIfAbsent(now(), for: .trialStart)
        readTrialStartIfNeeded()
        guard trialHasStarted else { return }
        MidgarLog.info("Trial started at the first play of the library's own music", category: .purchases)
        FunnelSignals.shared.noteTrialStarted()
        refreshTrialPhase()
        Task { await TrialReminderScheduler.shared.refresh() }
    }

    /// Reported while a track is really playing, with time moving on it,
    /// however it began: a tap, a resumed queue, the next song arriving. That
    /// is what starts a waiting second look. A track that only loaded, or a
    /// file that could not be opened, spends nothing; neither does the sample
    /// album. A play that lands before the entitlements have answered waits
    /// for them, so someone who paid never spends their second look in the
    /// first second of a launch.
    func noteOwnMusicPlaying(_ track: Track) {
        guard state == .secondLookReady, !secondLookStampFailed, !SampleMusicService.isSample(track.fileURL) else { return }
        guard hasLoadedEntitlements else {
            secondLookPlayIsWaiting = true
            return
        }
        beginSecondLook()
    }

    /// Stamps the second look's start, add-only like every trial date, and
    /// moves the runway onto it: seven free days from now, the welcome-back
    /// price with them. Under `--trial-day` the start lives in memory only.
    private func beginSecondLook() {
        secondLookPlayIsWaiting = false
        guard state == .secondLookReady else { return }
        if trialClockIsOverridden {
            secondLookStart = now()
        } else {
            dates.stampIfAbsent(now(), for: .secondLookStart)
            secondLookStart = dates.date(for: .secondLookStart)
        }
        guard let secondLookStart else {
            secondLookStampFailed = true
            MidgarLog.error("Second look not started this launch: its date did not reach the Keychain", category: .purchases)
            return
        }
        trialStart = secondLookStart
        MidgarLog.info("Second look started: the person's own music is playing again", category: .purchases)
        FunnelSignals.shared.noteSecondLookStarted()
        refreshTrialPhase()
        NotificationCenter.default.post(name: Self.secondLookDidStart, object: nil)
        Task {
            await TrialReminderScheduler.shared.refresh()
            await loadLapsedOfferIfNeeded()
        }
    }

    /// Called by both paywalls once their offers have loaded, and recorded with
    /// the schema's generic `paywall` placement because both are one view
    /// whichever surface opens them, except the iPhone's sidebar, whose opens
    /// are counted as `sidebar`; the review policy hears it too. The
    /// `--trial-day` clock is a fiction, so nothing it produces reaches the
    /// counts a pricing decision is made from.
    func notePaywallShown(placement: MidgarSignal.Placement = .paywall) {
        guard !trialClockIsOverridden else { return }
        MidgarPaywallMoments.noteShown(placement: placement)
    }

    /// Called by each paywall whenever it draws its plans, so a campaign is
    /// counted as seen where its price really was.
    func notePlansShown() {
        guard !trialClockIsOverridden else { return }
        PlanCampaign.noteShown(offersToPresent)
    }

    /// Re-derives the trial day from the stored start, for a process that has
    /// lived across midnight; a purchase is never touched.
    func refreshTrialPhase() {
        guard !state.isPurchased else { return }
        readTrialStartIfNeeded()
        noteEditionTwoOpenedIfNeeded()
        setState(trialState())
    }

    #if DEBUG
    /// `--trial-day N` (1…60) moves the trial clock in memory only, so every day
    /// of the runway can be exercised and screenshotted without touching the
    /// Keychain that the real trial lives in. Day N means N − 1 days elapsed:
    /// day 7 is the last trial day (banner due), day 9 opens the welcome-back
    /// window and day 38 a second look, which the next play of the person's own
    /// music then starts. `--second-look-day M` (1…20) puts the clock on day M
    /// of a second look that has already started. The trial is taken to have
    /// run on Flaccy 2 unless `--returning` is given too, which makes this the
    /// first launch of Flaccy 2: a trial that has run out (day 8 onwards) then
    /// finds its second look waiting at once.
    private func applyTrialDayOverride() {
        let trialDay = Self.launchDay(after: "--trial-day", in: 1...60)
        let secondLookDay = Self.launchDay(after: "--second-look-day", in: 1...20)
        guard trialDay != nil || secondLookDay != nil else { return }
        let now = now()
        let secondLookOpensOnDay = TrialRunway.lengthDays + TrialRunway.secondLookAfterExpiryDays + 1
        let day = trialDay ?? secondLookOpensOnDay + (secondLookDay ?? 1)
        firstTrialStart = now.addingTimeInterval(-TimeInterval(day - 1) * TrialRunway.day)
        secondLookStart = secondLookDay.map { now.addingTimeInterval(-TimeInterval($0 - 1) * TrialRunway.day) }
        editionTwoOpened = CommandLine.arguments.contains("--returning") ? now : nil
        trialStart = TrialRunway.runwayStart(trialStart: firstTrialStart, secondLookStart: secondLookStart)
        trialHasStarted = true
        trialDayOverrideActive = true
        MidgarLog.info(
            "Trial clock overridden: day \(day) (elapsed \(day - 1) d), second look day \(secondLookDay.map(String.init) ?? "none"), Flaccy 2 first opened \(editionTwoOpened == nil ? "before the trial ended" : "now")",
            category: .purchases
        )
    }

    private static func launchDay(after flag: String, in range: ClosedRange<Int>) -> Int? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: flag),
              arguments.indices.contains(index + 1),
              let day = Int(arguments[index + 1]),
              range.contains(day)
        else { return nil }
        return day
    }
    #endif

    /// Reads StoreKit and the ledger again. Without a store (a test host or a
    /// screenshot seed) the trial clock alone decides.
    func refresh() async {
        guard let store else {
            refreshTrialPhase()
            noteEntitlementsLoaded()
            await loadLapsedOfferIfNeeded()
            return
        }
        await store.refresh()
        apply(await store.entitlements)
        await loadLapsedOfferIfNeeded()
    }

    @discardableResult
    func loadOffersIfNeeded() async -> [PurchaseOffer] {
        if !offers.isEmpty { return offers }
        do {
            guard let products = try await productsOnSale() else { return [] }
            noteWelcomeProduct(in: products)
            var loaded: [PurchaseOffer] = []
            if let yearly = products.first(where: { $0.id == FlaccyProducts.yearly }) {
                loaded.append(PurchaseOffer(plan: .yearly, storeProduct: yearly))
            }
            if let monthly = products.first(where: { $0.id == FlaccyProducts.universalMonthly }) {
                loaded.append(PurchaseOffer(plan: .monthly, storeProduct: monthly))
            }
            if let lifetime = products.first(where: { $0.id == FlaccyProducts.lifetime }) {
                loaded.append(PurchaseOffer(plan: .lifetime, storeProduct: lifetime))
            }
            guard !loaded.isEmpty else {
                MidgarLog.notice("The App Store returned none of Flaccy's plans", category: .purchases)
                return []
            }
            offers = loaded
            MidgarLog.info(
                "Loaded offers: \(loaded.map { "\($0.plan.rawValue)=\($0.displayPrice)" }.joined(separator: ", ")) (welcome back: \(lapsedOfferExists))",
                category: .purchases
            )
            NotificationCenter.default.post(name: Self.stateDidChange, object: nil)
        } catch {
            MidgarLog.error("Offers load failed: \(error)", category: .purchases)
        }
        return offers
    }

    /// What the App Store sells, or the posed products a Debug launch was asked to show in their place. Nil without a
    /// store to ask.
    private func productsOnSale() async throws -> [StoreProduct]? {
        #if DEBUG
        if PosedPrices.areAskedFor { return PosedPrices.products() }
        #endif
        return try await store?.products()
    }

    /// Every products fetch records whether the welcome-back product exists
    /// cheaper than Lifetime and keeps it, so the welcome-back price needs no
    /// second round trip when the window opens. A fetch without Lifetime cannot
    /// compare the two and leaves the record as it was.
    private func noteWelcomeProduct(in products: [StoreProduct]) {
        let product = products.first { $0.id == FlaccyProducts.welcomeLifetime }
        if let product, let lifetime = products.first(where: { $0.id == FlaccyProducts.lifetime }) {
            let discounted = Self.regularPrice(against: lifetime, welcome: product) != nil
            welcomeProductSeenThisSession = discounted
            UserDefaults.standard.set(discounted, forKey: Self.welcomeProductSeenKey)
        }
        let changed = (welcomeProduct == nil) != (product == nil)
        welcomeProduct = product
        if changed {
            NotificationCenter.default.post(name: Self.stateDidChange, object: nil)
        }
    }

    /// The welcome-back lifetime product is only surfaced while its window is
    /// open for an expired trial (`lifetimeOfferToPresent` gates on that), and
    /// is fetched again only when no products fetch has captured it yet.
    func loadLapsedOfferIfNeeded() async {
        await loadOffersIfNeeded()
        refreshTrialPhase()
        guard case .available = lapsedOfferState, welcomeProduct == nil else { return }
        do {
            guard let products = try await productsOnSale() else { return }
            noteWelcomeProduct(in: products)
            guard let offer = lapsedLifetimeOffer else {
                MidgarLog.info("Welcome-back window open but the App Store has no welcome-back product cheaper than Lifetime", category: .purchases)
                return
            }
            MidgarLog.info(
                "Loaded welcome-back offer: \(offer.displayPrice) (usually \(offer.regularPrice ?? "unknown"))",
                category: .purchases
            )
        } catch {
            MidgarLog.error("Welcome-back product load failed: \(error)", category: .purchases)
        }
    }

    /// "Usually <regular>" is only honest when both prices are quoted in the same
    /// known currency and the welcome-back price is actually lower.
    private static func regularPrice(against regular: StoreProduct?, welcome: StoreProduct) -> String? {
        guard let regular,
              let currency = regular.currencyCode,
              currency == welcome.currencyCode,
              welcome.price < regular.price
        else { return nil }
        return regular.displayPrice
    }

    enum PurchaseOutcome {
        case purchased
        case pending
        case cancelled
    }

    /// Buys the offer's product with the confirmation sheet anchored to `anchor`,
    /// the paywall's scene or window. An Apple TV shows it over whatever is on the screen.
    func purchase(_ offer: PurchaseOffer, confirmIn anchor: PurchaseAnchor?) async throws -> PurchaseOutcome {
        guard let store else { throw PurchaseFailure.other }
        let productID = offer.storeProduct.id
        let result: MidgarPurchaseResult
        do {
            #if os(tvOS)
            result = try await store.purchase(productID)
            #else
            if let anchor {
                result = try await store.purchase(productID, confirmIn: anchor)
            } else {
                result = try await store.purchase(productID)
            }
            #endif
        } catch let error as MidgarStoreError where PurchaseFailure.isCancellation(error) {
            MidgarLog.info("Purchase cancelled by user", category: .purchases)
            return .cancelled
        } catch let error as MidgarStoreError {
            MidgarLog.error("Purchase of \(productID) failed: \(error)", category: .purchases)
            throw PurchaseFailure(error)
        }
        switch result {
        case .purchased:
            apply(await store.entitlements)
            if !state.isPurchased {
                MidgarLog.error("Purchase of \(productID) completed without granting \(FlaccyProducts.entitlement)", category: .purchases)
            }
            MidgarLog.info(
                "Purchase completed for \(offer.plan.rawValue)\(offer.isWelcomeBack ? " (welcome back)" : "")",
                category: .purchases
            )
            return .purchased
        case .pending:
            MidgarLog.info("Purchase pending external approval", category: .purchases)
            return .pending
        case .cancelled:
            MidgarLog.info("Purchase cancelled by user", category: .purchases)
            return .cancelled
        }
    }

    enum RestoreOutcome {
        case restored
        case nothingToRestore
        case cancelled
        case failed
    }

    /// Syncs with the App Store, reports what the account owns to the ledger and
    /// re-reads it. A purchase found on the device counts as restored even when
    /// the sync itself failed.
    func restore() async -> RestoreOutcome {
        guard let store else { return .failed }
        var failure: MidgarStoreError?
        do {
            try await store.restore()
        } catch let error as MidgarStoreError {
            failure = error
            MidgarLog.error("Restore failed: \(error)", category: .purchases)
        } catch {
            failure = .storeKit(String(describing: error))
            MidgarLog.error("Restore failed: \(error)", category: .purchases)
        }
        apply(await store.entitlements)
        let outcome: RestoreOutcome
        if state.isPurchased {
            outcome = .restored
        } else if let failure {
            outcome = PurchaseFailure.isCancellation(failure) ? .cancelled : .failed
        } else {
            outcome = .nothingToRestore
        }
        MidgarLog.info("Restore finished: \(outcome)", category: .purchases)
        return outcome
    }

    func markRunwayPromptShown() {
        runwayPromptShownCached = true
        guard !trialClockIsOverridden else {
            MidgarLog.info("Runway prompt stamp skipped under --trial-day", category: .purchases)
            return
        }
        dates.stampIfAbsent(now(), for: .runwayPromptShown)
    }

    func loadProof() async -> PaywallProof {
        await Self.readProof(playsAreScrobbled: LastFMService.shared.isAuthenticated)
    }

    @concurrent
    nonisolated private static func readProof(playsAreScrobbled: Bool) async -> PaywallProof {
        proofSnapshot(playsAreScrobbled: playsAreScrobbled)
    }

    /// The paywall's proof counts, read synchronously for a caller that is
    /// already off the main actor, such as Home's feed builder.
    nonisolated static func proofSnapshot(playsAreScrobbled: Bool, database db: DatabaseManager = .shared) -> PaywallProof {
        do {
            let totals = try db.libraryTotals()
            return PaywallProof(
                trackCount: totals.tracks,
                losslessTrackCount: totals.lossless,
                totalDurationSeconds: totals.seconds,
                plays: try db.scrobbleCount(submittedOnly: playsAreScrobbled),
                playsAreScrobbled: playsAreScrobbled,
                lyricsMatched: try db.lyricsMatchedCount(),
                coversResolved: try db.coversResolvedCount(),
                aiReviewedTracks: try db.aiReviewedTrackCount()
            )
        } catch {
            MidgarLog.error("Paywall proof counts failed: \(error.localizedDescription)", category: .purchases)
            return .empty
        }
    }

    /// An Ask to Buy approval, an offer code, a renewal, a refund or a purchase
    /// on another device arrives here, after the store has already handled it.
    private func listenForStoreEvents() {
        guard storeEventsTask == nil, let store else { return }
        storeEventsTask = Task { [weak self] in
            for await event in await store.events() {
                if case .refused(let productID) = event {
                    MidgarLog.error("The store refused an unverified transaction for \(productID)", category: .purchases)
                }
                guard let self else { return }
                self.apply(await store.entitlements)
            }
        }
    }

    /// A campaign that starts or stops changes what the plans cost at once,
    /// wherever a price is on screen, and what the reminders may promise.
    private func followCampaigns() {
        guard campaignTask == nil else { return }
        campaignTask = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: MidgarOffers.didChange).map({ _ in () }) {
                await self?.campaignsChanged()
            }
        }
        Task { await campaignsChanged() }
    }

    func campaignsChanged() async {
        guard await campaign.refresh() else { return }
        NotificationCenter.default.post(name: Self.stateDidChange, object: nil)
        await TrialReminderScheduler.shared.refresh()
    }

    private func apply(_ entitlements: [MidgarEntitlement]) {
        readTrialStartIfNeeded()
        noteEditionTwoOpenedIfNeeded()
        if let pro = entitlements.first(where: { $0.name == FlaccyProducts.entitlement }), !purchaseIsSetAside {
            setState(.purchased(Self.plan(for: pro)))
        } else {
            setState(trialState())
        }
        noteEntitlementsLoaded()
        Task { await noteRenewalBesideLifetime() }
    }

    private func noteRenewalBesideLifetime() async {
        let renews = state == .purchased(.lifetime) ? await SubscriptionRenewal.isComing() : false
        guard renews != renewsBesideLifetime else { return }
        renewsBesideLifetime = renews
        MidgarLog.info("A subscription renews beside Lifetime: \(renews)", category: .purchases)
        NotificationCenter.default.post(name: Self.stateDidChange, object: nil)
    }

    /// Announced on both names once: surfaces that only observe `stateDidChange`
    /// still re-render after the first load, even when the state did not move.
    private func noteEntitlementsLoaded() {
        guard !hasLoadedEntitlements else { return }
        hasLoadedEntitlements = true
        NotificationCenter.default.post(name: Self.entitlementsDidLoad, object: nil)
        NotificationCenter.default.post(name: Self.stateDidChange, object: nil)
        noteSecondLookOfferedIfReady()
        if secondLookPlayIsWaiting { beginSecondLook() }
    }

    /// Counted once the entitlements confirm nobody paid, which is the first
    /// moment Home may show the second look's card.
    private func noteSecondLookOfferedIfReady() {
        guard hasLoadedEntitlements, state == .secondLookReady else { return }
        FunnelSignals.shared.noteSecondLookOffered()
    }

    /// A lifetime unlock never expires; a subscription is the yearly plan
    /// unless it is the monthly one. The store already keeps the longer-lived
    /// grant when someone holds both.
    private static func plan(for entitlement: MidgarEntitlement) -> PurchasePlan {
        guard entitlement.kind == .subscription else { return .lifetime }
        return entitlement.productID == FlaccyProducts.universalMonthly ? .monthly : .yearly
    }

    private func trialState() -> EntitlementState {
        guard trialHasStarted else { return .trialNotStarted }
        let now = now()
        let secondLook = TrialRunway.secondLook(
            trialStart: firstTrialStart, secondLookStart: secondLookStart, editionTwoOpened: editionTwoOpened, now: now
        )
        if secondLook == .ready { return .secondLookReady }
        switch TrialRunway.phase(start: trialStart, now: now) {
        case .trial(let daysRemaining): return .trial(daysRemaining: daysRemaining)
        case .expired: return .expired
        }
    }

    private func setState(_ newState: EntitlementState) {
        guard newState != state else { return }
        MidgarLog.info("Entitlement state \(state) -> \(newState)", category: .purchases)
        state = newState
        if newState.isPurchased {
            Task { await TrialReminderScheduler.shared.cancelAll() }
        }
        NotificationCenter.default.post(name: Self.stateDidChange, object: nil)
        noteSecondLookOfferedIfReady()
    }

    func requestPaywall() {
        MidgarLog.info("Playback gated, requesting paywall", category: .purchases)
        NotificationCenter.default.post(name: Self.paywallRequired, object: nil)
    }
}

/// Where the trial's add-only dates are kept: the Keychain in the app, memory
/// in a test that walks the runway day by day.
protocol TrialDateStoring {
    func lookup(_ account: TrialClock.Account) -> TrialClock.Lookup
    func stampIfAbsent(_ date: Date, for account: TrialClock.Account)
}

extension TrialDateStoring {

    func date(for account: TrialClock.Account) -> Date? {
        guard case .found(let date) = lookup(account) else { return nil }
        return date
    }
}

struct KeychainTrialDates: TrialDateStoring {

    func lookup(_ account: TrialClock.Account) -> TrialClock.Lookup {
        TrialClock.lookup(account)
    }

    func stampIfAbsent(_ date: Date, for account: TrialClock.Account) {
        TrialClock.stampIfAbsent(date, for: account)
    }
}

/// Persists the trial's add-only dates in the Keychain so they survive
/// reinstalls; stored after-first-unlock and never synced to iCloud. Every
/// account shares one query shape, and `trialStart` keeps the name it has
/// always had, so existing trials are read back unchanged.
enum TrialClock {

    enum Account: String {
        case trialStart
        case runwayPromptShown
        case secondLookStart
        case editionTwoOpened
    }

    /// Absent and unreadable are different answers: before first unlock the
    /// Keychain refuses every read, and that must never pass for "no trial yet".
    enum Lookup {
        case found(Date)
        case absent
        case unreadable(OSStatus)
    }

    #if os(macOS)
    private static let service = "com.midgarcorp.flaccy.mac"
    #else
    private static let service = "com.midgarcorp.flaccy.trial"
    #endif

    /// True under the DEBUG `--memory-audit` and `--skip-keychain` flags, when
    /// a run must neither read the Keychain nor leave anything in it: an
    /// unsigned Mac build is on no item's access list, and an item it wrote
    /// would stop the real app on a system prompt.
    private static var keychainIsSetAside: Bool {
        #if DEBUG
        CommandLine.arguments.contains("--memory-audit") || CommandLine.arguments.contains("--skip-keychain")
        #else
        false
        #endif
    }

    static func lookup(_ account: Account) -> Lookup {
        if keychainIsSetAside { return .absent }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess else {
            return status == errSecItemNotFound ? .absent : .unreadable(status)
        }
        guard let data = item as? Data,
              let interval = TimeInterval(String(decoding: data, as: UTF8.self))
        else { return .unreadable(status) }
        return .found(Date(timeIntervalSinceReferenceDate: interval))
    }

    static func stampIfAbsent(_ date: Date, for account: Account) {
        if keychainIsSetAside { return }
        let data = Data(String(date.timeIntervalSinceReferenceDate).utf8)
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account.rawValue,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            kSecValueData as String: data,
        ]
        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status != errSecSuccess && status != errSecDuplicateItem {
            MidgarLog.error("Failed to store \(account.rawValue) in Keychain (status \(status))", category: .purchases)
        }
    }
}
