import FlaccyCore
import Foundation
import MidgarCommerce
import MidgarOffersUI

/// Every sentence the paywall, the Settings entitlement row, the day-6 runway
/// and the reminder consent alert put on screen, written once for both Apple
/// clients so iOS and the Mac cannot drift a word — or a rounding — apart.
enum PaywallCopy {

    static func proofTitle(for state: EntitlementState) -> String {
        state == .expired
            ? String(localized: "Everything you set up stays")
            : String(localized: "What you've set up so far")
    }

    static func proofLine(_ line: PaywallProof.Line) -> String {
        switch line {
        case .lossless(let tracks, let hours):
            return losslessLine(tracks: tracks, hours: hours)
        case .scrobbled(let plays):
            return plays == 1
                ? String(localized: "1 play scrobbled to Last.fm")
                : String(localized: "\(plays) plays scrobbled to Last.fm")
        case .playsCounted(let plays):
            return plays == 1
                ? String(localized: "1 play counted")
                : String(localized: "\(plays) plays counted")
        case .lyrics(let songs):
            return songs == 1
                ? String(localized: "1 song with synced lyrics")
                : String(localized: "\(songs) songs with synced lyrics")
        case .covers(let covers):
            return covers == 1
                ? String(localized: "1 album cover found")
                : String(localized: "\(covers) album covers found")
        case .aiReviewed(let tracks):
            return tracks == 1
                ? String(localized: "1 track reviewed by AI")
                : String(localized: "\(tracks) tracks reviewed by AI")
        }
    }

    private static func losslessLine(tracks: Int, hours: Int) -> String {
        let tracksText = tracks == 1
            ? String(localized: "1 lossless track")
            : String(localized: "\(tracks) lossless tracks")
        guard hours > 0 else { return tracksText }
        let hoursText = hours == 1
            ? String(localized: "1 hour of music")
            : String(localized: "\(hours) hours of music")
        return [tracksText, hoursText].joinedByDots()
    }

    /// The plan card names the product exactly as App Store Connect does, so
    /// the welcome-back unlock is never mistaken for the regular Lifetime at a
    /// different price — by a reader, or by App Review.
    static func lifetimeTitle(for offer: PurchaseOffer?) -> String {
        offer?.isWelcomeBack == true
            ? String(localized: "Lifetime · Welcome Back").dotsKept
            : String(localized: "Lifetime")
    }

    /// The welcome-back title already carries the offer, so its card drops the
    /// badge rather than wrapping the product name around one. A campaign's
    /// says what is saved.
    static func lifetimeBadge(for offer: PurchaseOffer?) -> String? {
        if let campaign = offer?.campaign { return campaign.savedBadge()?.localizedUppercase }
        return offer?.isWelcomeBack == true ? nil : String(localized: "PAY ONCE")
    }

    static func yearlyBadge(for offer: PurchaseOffer?) -> String? {
        offer?.campaign?.savedBadge()?.localizedUppercase
    }

    /// What the plan costs without the campaign that lowers its price, to be
    /// drawn struck through beside it.
    static func struckPrice(for offer: PurchaseOffer?) -> String? {
        offer?.campaign?.regularDisplay
    }

    /// Restore's own words, and while a campaign lowers a price the question
    /// whether the person has it already, so nobody pays twice.
    static func restoreTitle(for offers: [PurchaseOffer]) -> String {
        offers.contains { $0.campaign != nil } ? MidgarPlanOffer.alreadyHaveIt : String(localized: "Restore Purchases")
    }

    /// The welcome-back window names its end date and, only when honest, the
    /// usual price; otherwise Lifetime is priced against Yearly when both are
    /// quoted in the same currency. A family-shareable product says so last.
    static func lifetimeCaption(
        lifetime: PurchaseOffer?, yearly: PurchaseOffer?, welcomeBackEnds: Date?, on day: Date = Date()
    ) -> String {
        var lines = [lifetime?.campaign?.detail].compactMap { $0 }
        if let lifetime, lifetime.isWelcomeBack, let welcomeBackEnds {
            lines.append(String(localized: "Welcome-back price, available until \(welcomeBackEnds.formatted(.dateTime.day().month(.wide)))."))
            if let regular = lifetime.usualPrice(on: day) {
                lines.append(usualPriceLine(regular))
            }
        } else if let years = yearsOfYearly(lifetime: lifetime, yearly: yearly) {
            lines.append(String(localized: "Pay once, use it for life. Less than \(years) years of Yearly."))
        } else {
            lines.append(String(localized: "Pay once, use it for life. Nothing renews."))
        }
        if lifetime?.storeProduct.isFamilyShareable == true {
            lines.append(String(localized: "Shareable with your family"))
        }
        return lines.joined(separator: "\n")
    }

    /// What Lifetime usually costs. A price may bring a period of its own, as the Danish "299,00 kr." does, and the
    /// sentence then ends with that one.
    static func usualPriceLine(_ price: String) -> String {
        let sentence = String(localized: "Usually \(price).")
        return sentence.hasSuffix("..") ? String(sentence.dropLast()) : sentence
    }

    private static func yearsOfYearly(lifetime: PurchaseOffer?, yearly: PurchaseOffer?) -> Int? {
        guard let lifetime, let yearly,
              let currency = lifetime.storeProduct.currencyCode,
              currency == yearly.storeProduct.currencyCode
        else { return nil }
        return PaywallPricing.yearsOfYearly(lifetime: lifetime.storeProduct.price, yearly: yearly.storeProduct.price)
    }

    static func yearlyCaption(for offer: PurchaseOffer?) -> String {
        [offer?.campaign?.detail, String(localized: "Renews yearly. Cancel anytime.")].compactMap { $0 }.joined(separator: "\n")
    }

    /// The name of the plan that is paid by the month. "Monthly" alone is how often a recap is sent, which other
    /// languages say with another word.
    static var monthlyTitle: String {
        String(localized: "plan.monthly", defaultValue: "Monthly", comment: "Name of the plan paid by the month, beside Yearly and Lifetime")
    }

    static var monthlyCaption: String {
        String(localized: "Renews monthly. Cancel anytime.")
    }

    static func monthlyPrice(_ offer: PurchaseOffer) -> String {
        String(localized: "\(offer.displayPrice)/mo")
    }

    /// How the subscriptions among `offers` renew, or nil when none of them does.
    static func renewalFootnote(for offers: [PurchaseOffer]) -> String? {
        guard let yearly = offers.first(where: { $0.plan == .yearly }) else { return nil }
        guard let monthly = offers.first(where: { $0.plan == .monthly }) else {
            return String(localized: "Yearly renews automatically at \(yearly.displayPrice)/year until canceled. Manage or cancel in your Apple Account settings.")
        }
        return String(localized: "Yearly renews automatically at \(yearly.displayPrice)/year and Monthly at \(monthly.displayPrice)/month until canceled. Manage or cancel in your Apple Account settings.")
    }

    /// Said once Lifetime is owned while a subscription still renews, since the App Store goes on charging for it.
    static var renewalToTurnOff: String {
        String(localized: "Your subscription still renews. Turn it off so you are not charged again.")
    }

    /// The line under the plan of someone who subscribes.
    static func subscriberLine(_ plan: PurchasePlan) -> String {
        plan == .monthly
            ? String(localized: "Monthly · everything in Flaccy is open").dotsKept
            : String(localized: "Yearly · everything in Flaccy is open").dotsKept
    }

    /// The line under the plan of someone who owns Lifetime.
    static func ownerLine(subscriptionRenews: Bool) -> String {
        subscriptionRenews ? renewalToTurnOff : String(localized: "Everything in Flaccy, yours for good")
    }

    /// Shown once, above the button, after someone backs out of Lifetime at Apple's sheet and Yearly is selected for them.
    static func cheaperPlanLine(yearly: PurchaseOffer) -> String {
        String(localized: "Prefer to start smaller? Yearly unlocks everything for \(yearly.displayPrice) a year.")
    }

    static func purchaseTitle(plan: PurchasePlan, offer: PurchaseOffer?) -> String {
        switch plan {
        case .monthly:
            return offer.map { String(localized: "Start Monthly · \($0.displayPrice)").dotsKept } ?? String(localized: "Start Monthly")
        case .yearly:
            return offer.map { String(localized: "Start Yearly · \($0.displayPrice)").dotsKept } ?? String(localized: "Start Yearly")
        case .lifetime:
            return offer.map { String(localized: "Get Lifetime · \($0.displayPrice)").dotsKept } ?? String(localized: "Get Lifetime")
        }
    }

    static func purchaseSubline(plan: PurchasePlan) -> String {
        switch plan {
        case .monthly: return monthlyCaption
        case .yearly: return String(localized: "Renews yearly. Cancel anytime.")
        case .lifetime: return String(localized: "One-time purchase. No subscription.")
        }
    }

    static func purchaseHint(plan: PurchasePlan) -> String {
        switch plan {
        case .monthly: return String(localized: "Subscribes for a month, renewing automatically until canceled")
        case .yearly: return String(localized: "Subscribes for a year, renewing automatically until canceled")
        case .lifetime: return String(localized: "Buys lifetime access with a one-time purchase")
        }
    }

    /// `.trial(daysRemaining: 1)` covers the whole last day, so the line never
    /// promises "tomorrow" — it says what is true for all twenty-four hours.
    static func statusLine(for state: EntitlementState) -> String {
        switch state {
        case .trialNotStarted:
            return trialStartsLine
        case .trial(let daysRemaining) where daysRemaining <= TrialRunway.runwayBannerAtDaysRemaining:
            return lastDayLine
        case .trial(let daysRemaining):
            return String(localized: "\(daysRemaining) days left in your trial")
        case .expired:
            return String(localized: "Your trial has ended. Everything you set up is still here.")
        case .secondLookReady:
            return secondLookLine
        case .purchased(.lifetime):
            return String(localized: "Lifetime unlocked. Thank you.")
        case .purchased(.monthly), .purchased(.yearly):
            return String(localized: "Flaccy Pro is active. Thank you.")
        }
    }

    /// The trial only counts from the first song of the person's own, which is
    /// worth saying wherever the trial comes up before that song has played. No
    /// store subscription stands behind it, so nothing is charged when it ends.
    static var trialStartsLine: String {
        String(localized: "Your \(TrialRunway.lengthDays)-day free trial starts the first time you play your own music. Nothing is charged when it ends.")
    }

    /// The second look counts from a play too, so it is told the same way
    /// wherever it waits: Home's card, the paywall, Settings and the reminder.
    static var secondLookLine: String {
        String(localized: "\(TrialRunway.lengthDays) more free days start the next time you play your music.")
    }

    /// What waits on a play of the person's own music, if anything does.
    static func waitingLine(for state: EntitlementState) -> String? {
        switch state {
        case .trialNotStarted: trialStartsLine
        case .secondLookReady: secondLookLine
        case .trial, .expired, .purchased: nil
        }
    }

    static var secondLookTitle: String {
        String(localized: "Flaccy. Again.")
    }

    /// Flaccy's best, the same for everyone who comes back whichever version
    /// they left on, and true on the iPhone, the iPad and the Mac alike.
    static var secondLookHighlights: [String] {
        [
            String(localized: "A real equalizer with a setting for every output"),
            String(localized: "Synced lyrics you can share as a video"),
            String(localized: "Your own server, streamed or kept offline"),
            String(localized: "iPhone, iPad, Mac and Apple Watch on one purchase"),
        ]
    }

    static var secondLookPlay: String {
        String(localized: "Play My Music")
    }

    static var secondLookStartedToast: String {
        String(localized: "\(TrialRunway.lengthDays) free days have started. Enjoy your music.")
    }

    static var lastDayLine: String {
        String(localized: "Less than a day left in your trial")
    }

    static var runwayToast: String {
        String(localized: "Less than a day left in your trial — Lifetime is one payment, no subscription.")
    }

    /// The Settings entitlement sentence while there is still something to
    /// buy: the trial counts down toward one payment, its last day in the words
    /// `lastDayLine` uses, an ended trial names the price, and the welcome-back
    /// window quotes its offer against the usual price only when that is
    /// honest. Nil once purchased — each client has its own thank-you there.
    static func settingsSentence(state: EntitlementState, lifetime: PurchaseOffer?, on day: Date = Date()) -> String? {
        switch state {
        case .purchased:
            return nil
        case .trialNotStarted:
            guard let price = lifetime?.displayPrice else {
                return String(localized: "Your \(TrialRunway.lengthDays)-day free trial starts with your own music")
            }
            return String(localized: "Trial starts with your own music · \(price), one payment").dotsKept
        case .trial(let daysRemaining) where daysRemaining <= TrialRunway.runwayBannerAtDaysRemaining:
            return lifetime.map { String(localized: "Less than a day left · \($0.displayPrice), one payment").dotsKept } ?? lastDayLine
        case .trial(let daysRemaining):
            guard let price = lifetime?.displayPrice else {
                return String(localized: "\(daysRemaining) days left in your free trial")
            }
            return String(localized: "\(daysRemaining) days left · \(price), one payment").dotsKept
        case .secondLookReady:
            return secondLookLine
        case .expired:
            guard let lifetime else { return String(localized: "Your free trial has ended") }
            guard lifetime.isWelcomeBack else {
                return String(localized: "Your trial ended · Lifetime is \(lifetime.displayPrice), one payment").dotsKept
            }
            guard let regular = lifetime.usualPrice(on: day) else {
                return String(localized: "Your trial ended · Welcome-back price \(lifetime.displayPrice)").dotsKept
            }
            return String(localized: "Your trial ended · Welcome-back price \(lifetime.displayPrice), usually \(regular)").dotsKept
        }
    }

    /// The titlebar pill's short form of the same state; nil once purchased,
    /// and nil before the trial starts, because a nudge to buy has no place
    /// before a single song of the person's own has played. A second look is
    /// good news, not a nudge, so it is named.
    static func pillLine(state: EntitlementState, lifetime: PurchaseOffer?) -> String? {
        switch state {
        case .purchased, .trialNotStarted:
            return nil
        case .trial(let daysRemaining) where daysRemaining <= TrialRunway.runwayBannerAtDaysRemaining:
            return String(localized: "Under a day left · Get Lifetime").dotsKept
        case .trial(let daysRemaining):
            return String(localized: "Trial · \(daysRemaining) days left").dotsKept
        case .secondLookReady:
            return String(localized: "Welcome back · \(TrialRunway.lengthDays) free days").dotsKept
        case .expired:
            if let lifetime, lifetime.isWelcomeBack {
                return String(localized: "Welcome back · Lifetime \(lifetime.displayPrice)").dotsKept
            }
            return String(localized: "Trial ended · Get Lifetime").dotsKept
        }
    }

    static var reminderConsentTitle: String {
        String(localized: "Reminders before your trial ends?")
    }

    /// Names all four notifications the consent covers, the two later ones by what they are about: someone deciding on day three
    /// whether to be reminded is not told to wait for a lower price.
    static var reminderConsentBody: String {
        String(localized: "Flaccy can send up to four notifications: two days before your trial ends, on the last day, and two later about Flaccy Pro. Nothing else. You can turn them off any time in Settings.")
    }

    /// The short form of the same four, beside the switch in Settings.
    nonisolated static var reminderSummary: String {
        String(localized: "Two reminders before your trial ends and two later about Flaccy Pro.")
    }

    static var remindMe: String {
        String(localized: "Remind Me")
    }

    static var noThanks: String {
        String(localized: "No Thanks")
    }

    static var notificationsOffHint: String {
        String(localized: "Turn on notifications for Flaccy in Settings")
    }
}

/// One thing the paywall lists under Everything included, worded once for iOS and the Mac.
struct PaywallFeature: Equatable {
    let symbolName: String
    let title: String
    let detail: String
    /// Shown only where Flaccy's AI models are offered.
    var needsModels = false
    /// Leads the list in a row of its own, larger than the rest.
    var isHighlight = false
}

extension PaywallCopy {

    static var includedTitle: String {
        String(localized: "Everything included")
    }

    /// The line under the headline that names what the purchase is for before the plans do.
    static var subhead: String {
        String(localized: "Lossless playback, synced lyrics and your whole library from Flaccy Server.")
    }

    /// What Flaccy does, Flaccy Server first because it reaches every other device the person owns. The iPhone and iPad list
    /// the AI features where the models are offered and the watch; the Mac lists its menu bar player instead.
    #if os(tvOS)
    /// What Flaccy Pro holds on the TV, where Discover, the equalizer and Recap have no page.
    static var features: [PaywallFeature] { [server, lossless, lyrics, playOn, everyDevice] }

    private static var playOn: PaywallFeature {
        PaywallFeature(
            symbolName: PlayOnCopy.buttonSymbol, title: String(localized: "Play On"),
            detail: String(localized: "Move the music between this Apple TV, your phone and your computer.")
        )
    }

    private static var everyDevice: PaywallFeature {
        PaywallFeature(
            symbolName: "checkmark.seal", title: String(localized: "One purchase, every device"),
            detail: String(localized: "iPhone, iPad, Mac, Apple Watch and Apple TV.")
        )
    }
    #else
    static var features: [PaywallFeature] {
        var list = [server, lossless, sound, discover]
        #if os(iOS)
        list += [cleanup, playlistMaker]
        #endif
        list += [lyrics, scrobbling, yearInMusic]
        #if os(iOS)
        list.append(watch)
        #elseif os(macOS)
        list.append(menuBar)
        #endif
        return list
    }
    #endif

    private static var server: PaywallFeature {
        #if os(iOS)
        let detail = String(localized: "Flaccy Server plays the music on your computer here, with playlists, loves, plays and song volumes in step.")
        #elseif os(tvOS)
        let detail = String(localized: "The music on your computer plays here, with playlists, loves and plays in step on all your devices.")
        #else
        let detail = String(localized: "Share this Mac's library with your iPhone and iPad, with playlists, loves, plays and song volumes in step.")
        #endif
        return PaywallFeature(
            symbolName: "server.rack", title: String(localized: "Your whole library, everywhere"), detail: detail, isHighlight: true
        )
    }

    private static var lossless: PaywallFeature {
        PaywallFeature(
            symbolName: "infinity",
            title: String(localized: "Gapless lossless playback"),
            detail: String(localized: "FLAC albums flow track to track with zero silence.")
        )
    }

    private static var sound: PaywallFeature {
        PaywallFeature(
            symbolName: "slider.vertical.3",
            title: String(localized: "Equalizer and Sound Check"),
            detail: String(localized: "Shape the sound, give any song its own volume, and even out loud and quiet albums.")
        )
    }

    private static var discover: PaywallFeature {
        PaywallFeature(
            symbolName: "sparkles",
            title: String(localized: "Discover, picked for you"),
            detail: String(localized: "Albums to own next from the music you play, with what is new from your artists and missing from your shelves.")
        )
    }

    private static var cleanup: PaywallFeature {
        PaywallFeature(
            symbolName: "wand.and.stars",
            title: String(localized: "AI tag cleanup"),
            detail: String(localized: "Scrambled filenames become real titles, artists and albums."),
            needsModels: true
        )
    }

    private static var playlistMaker: PaywallFeature {
        PaywallFeature(
            symbolName: "music.note.list",
            title: String(localized: "Playlists from a sentence"),
            detail: String(localized: "Describe a mood and get a playlist made from your own library."),
            needsModels: true
        )
    }

    private static var lyrics: PaywallFeature {
        PaywallFeature(
            symbolName: "text.quote",
            title: String(localized: "Synced lyrics"),
            detail: String(localized: "Time-synced lyrics that follow along as you listen.")
        )
    }

    private static var scrobbling: PaywallFeature {
        PaywallFeature(
            symbolName: "dot.radiowaves.left.and.right",
            title: String(localized: "Last.fm scrobbling"),
            detail: String(localized: "Every listen counted, with an offline queue that never drops a play.")
        )
    }

    private static var yearInMusic: PaywallFeature {
        PaywallFeature(
            symbolName: "calendar.badge.clock",
            title: String(localized: "Year in Music"),
            detail: String(localized: "A shareable recap built from your local play history.")
        )
    }

    #if os(iOS)
    private static var watch: PaywallFeature {
        PaywallFeature(
            symbolName: "applewatch",
            title: String(localized: "Standalone Apple Watch app"),
            detail: String(localized: "Sync tracks and play from your wrist, no phone needed.")
        )
    }
    #elseif os(macOS)
    private static var menuBar: PaywallFeature {
        PaywallFeature(
            symbolName: "menubar.dock.rectangle",
            title: String(localized: "Menu bar player & folder watching"),
            detail: String(localized: "Control playback from the menu bar; new files appear in your library instantly.")
        )
    }
    #endif
}
