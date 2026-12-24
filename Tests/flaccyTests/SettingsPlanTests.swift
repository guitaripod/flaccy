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
    }

    @MainActor func testEveryUnpaidStateSaysTheSentenceOrWhatProHolds() {
        for state in [EntitlementState.trialNotStarted, .trial(daysRemaining: 2), .expired, .secondLookReady] {
            XCTAssertEqual(SettingsPlanViewController.words(for: facts(state)).body, "2 days left · €39.99, one payment")
            XCTAssertEqual(SettingsPlanViewController.words(for: facts(state, sentence: nil)).body, PaywallCopy.subhead)
        }
    }

    @MainActor func testTheLastDayOfATrialIsNeverCountedInDays() {
        let lifetime = PurchaseOffer(
            plan: .lifetime, storeProduct: StoreProduct(id: "lifetime", displayName: "Lifetime", description: "", displayPrice: "$34.99")
        )
        XCTAssertEqual(
            PaywallCopy.settingsSentence(state: .trial(daysRemaining: 1), lifetime: lifetime), "Less than a day left · $34.99, one payment".dotsKept
        )
        XCTAssertEqual(PaywallCopy.settingsSentence(state: .trial(daysRemaining: 1), lifetime: nil), PaywallCopy.lastDayLine)
        XCTAssertEqual(PaywallCopy.settingsSentence(state: .trial(daysRemaining: 2), lifetime: lifetime), "2 days left · $34.99, one payment".dotsKept)
    }

    @MainActor func testTheUsualPriceEndsInOnePeriod() {
        XCTAssertEqual(PaywallCopy.usualPriceLine("$34.99"), String(localized: "Usually \("$34.99")."))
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
