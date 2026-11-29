import XCTest
@testable import FlaccyCore

final class PaywallPricingTests: XCTestCase {

    func testRoundsTheRatioUp() {
        XCTAssertEqual(PaywallPricing.yearsOfYearly(lifetime: 24.99, yearly: 7.99), 4)
        XCTAssertEqual(PaywallPricing.yearsOfYearly(lifetime: 19.99, yearly: 7.99), 3)
    }

    func testExactMultiplesAreNotRoundedUp() {
        XCTAssertEqual(PaywallPricing.yearsOfYearly(lifetime: 15.98, yearly: 7.99), 2)
        XCTAssertEqual(PaywallPricing.yearsOfYearly(lifetime: 30, yearly: 10), 3)
    }

    func testSamePriceIsNotWorthSaying() {
        XCTAssertNil(PaywallPricing.yearsOfYearly(lifetime: 7.99, yearly: 7.99))
    }

    func testCheaperThanYearlyIsNotWorthSaying() {
        XCTAssertNil(PaywallPricing.yearsOfYearly(lifetime: 5, yearly: 7.99))
    }

    func testACancelledLifetimeIsOfferedYearlyOnce() {
        XCTAssertTrue(offersYearly())
        XCTAssertFalse(offersYearly(alreadyOffered: true))
    }

    func testOnlyTheFullLifetimePriceEarnsIt() {
        XCTAssertFalse(offersYearly(cancelledLifetime: false))
        XCTAssertFalse(offersYearly(isWelcomeBack: true))
    }

    func testYearlyMustCostLess() {
        XCTAssertFalse(offersYearly(yearlyPrice: 34.99))
        XCTAssertFalse(offersYearly(yearlyPrice: 40))
        XCTAssertFalse(offersYearly(yearlyPrice: 0))
        XCTAssertFalse(offersYearly(yearlyPrice: nil))
    }

    func testAnOwnerIsNeverOfferedIt() {
        XCTAssertFalse(offersYearly(ownsPro: true))
    }

    private func offersYearly(
        cancelledLifetime: Bool = true,
        isWelcomeBack: Bool = false,
        yearlyPrice: Decimal? = 14.99,
        alreadyOffered: Bool = false,
        ownsPro: Bool = false
    ) -> Bool {
        PaywallPricing.offersYearlyAfterCancel(
            cancelledLifetime: cancelledLifetime,
            isWelcomeBack: isWelcomeBack,
            cancelledPrice: 34.99,
            yearlyPrice: yearlyPrice,
            alreadyOffered: alreadyOffered,
            ownsPro: ownsPro
        )
    }

    func testNoYearlyPriceGivesNothing() {
        XCTAssertNil(PaywallPricing.yearsOfYearly(lifetime: 24.99, yearly: 0))
        XCTAssertNil(PaywallPricing.yearsOfYearly(lifetime: 24.99, yearly: -1))
    }
}
