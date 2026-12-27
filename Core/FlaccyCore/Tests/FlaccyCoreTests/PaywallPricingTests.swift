import XCTest
@testable import FlaccyCore

final class PaywallPricingTests: XCTestCase {

    func testRoundsTheRatioUp() {
        XCTAssertEqual(PaywallPricing.yearsOfYearly(lifetime: 24.99, yearly: 7.99), 4)
        XCTAssertEqual(PaywallPricing.yearsOfYearly(lifetime: 19.99, yearly: 7.99), 3)
        XCTAssertEqual(PaywallPricing.yearsOfYearly(lifetime: 44.99, yearly: 24.99), 2)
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
        XCTAssertFalse(offersYearly(isDiscounted: true))
    }

    func testYearlyMustCostLess() {
        XCTAssertFalse(offersYearly(yearlyPrice: 44.99))
        XCTAssertFalse(offersYearly(yearlyPrice: 50))
        XCTAssertFalse(offersYearly(yearlyPrice: 0))
        XCTAssertFalse(offersYearly(yearlyPrice: nil))
    }

    func testAnOwnerIsNeverOfferedIt() {
        XCTAssertFalse(offersYearly(ownsPro: true))
    }

    private func offersYearly(
        cancelledLifetime: Bool = true,
        isDiscounted: Bool = false,
        yearlyPrice: Decimal? = 24.99,
        alreadyOffered: Bool = false,
        ownsPro: Bool = false
    ) -> Bool {
        PaywallPricing.offersYearlyAfterCancel(
            cancelledLifetime: cancelledLifetime,
            isDiscounted: isDiscounted,
            cancelledPrice: 44.99,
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
