import MidgarCommerce
import XCTest
@testable import flaccy

/// The plan page says the right words for every plan and stands its stage at a size that suits the page.
nonisolated final class SettingsPlanTests: XCTestCase {

    @MainActor private func facts(_ state: EntitlementState, sentence: String? = "2 days left · €39.99, one payment") -> SettingsPlanFacts {
        SettingsPlanFacts(state: state, sentence: sentence, albums: 12, tracks: 140, plays: nil)
    }

    @MainActor func testOwnersAreThankedAndNeverSold() {
        let lifetime = SettingsPlanViewController.words(for: facts(.purchased(.lifetime)))
        XCTAssertEqual(lifetime.name, String(localized: "Lifetime member"))
        XCTAssertFalse(lifetime.body.contains("€"))
        let yearly = SettingsPlanViewController.words(for: facts(.purchased(.yearly)))
        XCTAssertEqual(yearly.title, String(localized: "Flaccy Pro is active. Thank you."))
        let monthly = SettingsPlanViewController.words(for: facts(.purchased(.monthly)))
        XCTAssertEqual(monthly.title, yearly.title)
        XCTAssertEqual(monthly.body, PaywallCopy.subscriberLine(.monthly))
        XCTAssertNotEqual(monthly.body, yearly.body)
    }

    @MainActor func testAnOwnerWhoseMonthStillRenewsIsToldSoAndShownTheWayToEndIt() throws {
        var owner = facts(.purchased(.lifetime))
        XCTAssertEqual(try visibleActions(owner), [])
        owner.subscriptionRenews = true
        XCTAssertEqual(SettingsPlanViewController.words(for: owner).body, PaywallCopy.renewalToTurnOff)
        XCTAssertEqual(try visibleActions(owner), ["settings.manageSubscription"])
    }

    @MainActor func testOnlyAMonthlyPayerIsShownBothTheirSubscriptionAndThePlansBeyondIt() throws {
        XCTAssertEqual(try visibleActions(facts(.purchased(.monthly))), ["settings.plan.seePlans", "settings.manageSubscription"])
        XCTAssertEqual(try visibleActions(facts(.purchased(.yearly))), ["settings.manageSubscription"])
        XCTAssertEqual(try visibleActions(facts(.expired)), ["settings.plan.seePlans", "settings.restorePurchases"])
    }

    /// The page's buttons that show for `facts`, by their identifiers.
    @MainActor private func visibleActions(_ facts: SettingsPlanFacts) throws -> [String] {
        let page = SettingsPlanViewController()
        page.show(facts)
        page.loadViewIfNeeded()
        return try ["settings.plan.seePlans", "settings.restorePurchases", "settings.manageSubscription"].filter {
            try !XCTUnwrap(page.view.viewWithAccessibilityIdentifier($0), $0).isHidden
        }
    }

    @MainActor func testEveryUnpaidStateSaysTheSentenceOrWhatProHolds() {
        for state in [EntitlementState.trialNotStarted, .trial(daysRemaining: 2), .expired, .secondLookReady] {
            XCTAssertEqual(SettingsPlanViewController.words(for: facts(state)).body, "2 days left · €39.99, one payment")
            XCTAssertEqual(SettingsPlanViewController.words(for: facts(state, sentence: nil)).body, PaywallCopy.subhead)
        }
    }

    @MainActor func testTheLastDayOfATrialIsNeverCountedInDays() {
        let lifetime = PurchaseOffer(
            plan: .lifetime, storeProduct: StoreProduct(id: "lifetime", displayName: "Lifetime", description: "", displayPrice: "$44.99")
        )
        XCTAssertEqual(
            PaywallCopy.settingsSentence(state: .trial(daysRemaining: 1), lifetime: lifetime), "Less than a day left · $44.99, one payment".dotsKept
        )
        XCTAssertEqual(PaywallCopy.settingsSentence(state: .trial(daysRemaining: 1), lifetime: nil), PaywallCopy.lastDayLine)
        XCTAssertEqual(PaywallCopy.settingsSentence(state: .trial(daysRemaining: 2), lifetime: lifetime), "2 days left · $44.99, one payment".dotsKept)
    }

    @MainActor func testARaisedPriceIsNotCalledUsualUntilItHasStood() {
        let welcome = PurchaseOffer(
            plan: .lifetime,
            storeProduct: StoreProduct(id: "welcome", displayName: "Welcome Back", description: "", displayPrice: "$29.99"),
            isWelcomeBack: true,
            regularPrice: "$44.99"
        )
        let usualFrom = FlaccyProducts.lifetimePriceIsUsualFrom
        for (day, isSaid) in [(usualFrom.addingTimeInterval(-1), false), (usualFrom, true)] {
            let caption = PaywallCopy.lifetimeCaption(lifetime: welcome, yearly: nil, welcomeBackEnds: day, on: day)
            XCTAssertEqual(caption.contains("$44.99"), isSaid)
            let sentence = PaywallCopy.settingsSentence(state: .expired, lifetime: welcome, on: day)
            XCTAssertEqual(sentence?.contains("$44.99"), isSaid)
            XCTAssertEqual(sentence?.contains("$29.99"), true)
        }
    }

    @MainActor func testTheUsualPriceEndsInOnePeriod() {
        XCTAssertEqual(PaywallCopy.usualPriceLine("$44.99"), String(localized: "Usually \("$44.99")."))
        let danish = PaywallCopy.usualPriceLine("299,00 kr.")
        XCTAssertTrue(danish.contains("299,00 kr."))
        XCTAssertFalse(danish.contains(".."))
    }

    @MainActor func testStageStandsTallOnAPhoneAndNeverPastSquare() {
        XCTAssertEqual(SettingsPlanViewController.stageHeight(in: CGSize(width: 402, height: 874)), 350)
        XCTAssertEqual(SettingsPlanViewController.stageHeight(in: CGSize(width: 320, height: 500)), 220)
        XCTAssertLessThanOrEqual(SettingsPlanViewController.stageHeight(in: CGSize(width: 1194, height: 834)), 440)
    }

    @MainActor func testThePageShowsTheStageWithoutATableOrAPlaysDash() {
        let page = SettingsPlanViewController()
        page.show(SettingsPlanFacts(state: .trial(daysRemaining: 3), sentence: nil, albums: 1, tracks: 2, plays: nil))
        page.loadViewIfNeeded()
        XCTAssertEqual(page.view.accessibilityIdentifier, "settings.page.plan")
        XCTAssertNotNil(page.view.viewWithAccessibilityIdentifier("settings.plan.seePlans"))
    }
}

@MainActor private extension UIView {
    func viewWithAccessibilityIdentifier(_ identifier: String) -> UIView? {
        if accessibilityIdentifier == identifier { return self }
        return subviews.lazy.compactMap { $0.viewWithAccessibilityIdentifier(identifier) }.first
    }
}
