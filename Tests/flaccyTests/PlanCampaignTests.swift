import FlaccyCore
import Foundation
import MidgarCommerce
@testable import MidgarOffersUI
import Testing
import UIKit

#if os(tvOS)
@testable import Flaccy
#else
@testable import flaccy
#endif

/// What a campaign does to Flaccy's plans: which product stands in for which plan, at what price, and what gives way to it.
@MainActor
@Suite struct PlanCampaignTests {

    /// The offers and the App Store as a test wants them.
    private final class World {
        var offer: MidgarPlanOffer?
        var off: Set<String> = []
        var sold: [String: Decimal] = [:]
        var whileLoading: (() -> Void)?

        func campaign() -> PlanCampaign {
            PlanCampaign(
                current: { self.offer }, isOff: { self.off.contains($0) },
                product: { id in
                    self.whileLoading?()
                    self.whileLoading = nil
                    return self.sold[id].map { PlanCampaignTests.product(id, $0) }
                }
            )
        }
    }

    private static let shelf = "com.midgarcorp.flaccy.shelf.pro.winter"
    private static let start = Date(timeIntervalSince1970: 1_780_000_000)

    private static func product(_ id: String, _ price: Decimal) -> StoreProduct {
        StoreProduct(id: id, displayName: id, description: "", displayPrice: "$\(price)", price: price, currencyCode: "USD")
    }

    private static func offer(
        _ product: String = shelf, insteadOf plan: String = FlaccyProducts.lifetime, price: Decimal = 24, regular: Decimal = 40
    ) -> MidgarPlanOffer {
        MidgarPlanOffer(
            productID: product, insteadOf: plan, price: price, priceDisplay: "$\(price)", regular: regular, regularDisplay: "$\(regular)", detail: "Until January 6"
        )
    }

    private func manager(_ campaign: PlanCampaign, trialEnded: Bool = false) async -> PurchaseManager {
        let dates = FixedTrialDates()
        if trialEnded { dates.stampIfAbsent(Self.start.addingTimeInterval(-9 * 86_400), for: .trialStart) }
        dates.stampIfAbsent(Self.start.addingTimeInterval(-30 * 86_400), for: .editionTwoOpened)
        let manager = PurchaseManager(store: nil, campaign: campaign, dates: dates, now: { Self.start })
        await manager.refresh()
        return manager
    }

    @Test func aCampaignsProductTakesThePlaceOfItsPlanAndLeavesWithTheCampaign() async throws {
        let world = World()
        world.sold = [Self.shelf: 24]
        let manager = await manager(world.campaign())
        #expect(manager.offersToPresent.isEmpty)

        world.offer = Self.offer()
        await manager.campaignsChanged()
        let lifetime = try #require(manager.lifetimeOfferToPresent)
        #expect(lifetime.storeProduct.id == Self.shelf)
        #expect(manager.offersToPresent == [lifetime])
        #expect(PaywallCopy.lifetimeTitle(for: lifetime) == PaywallCopy.lifetimeTitle(for: nil))
        #expect(PaywallCopy.struckPrice(for: lifetime) == "$40")
        #expect(PaywallCopy.lifetimeBadge(for: lifetime) == Self.offer().savedBadge()?.localizedUppercase)
        #expect(PaywallCopy.lifetimeCaption(lifetime: lifetime, yearly: nil, welcomeBackEnds: nil).hasPrefix("Until January 6\n"))
        #expect(PaywallCopy.restoreTitle(for: manager.offersToPresent) == MidgarPlanOffer.alreadyHaveIt)

        world.offer = nil
        await manager.campaignsChanged()
        #expect(manager.lifetimeOfferToPresent == nil)
        #expect(PaywallCopy.restoreTitle(for: manager.offersToPresent) != MidgarPlanOffer.alreadyHaveIt)
    }

    @Test func aCampaignForYearlyLowersYearlyOnly() async throws {
        let world = World()
        world.sold = [Self.shelf: 9]
        world.offer = Self.offer(insteadOf: FlaccyProducts.yearly, price: 9, regular: 15)
        let manager = await manager(world.campaign())
        await manager.campaignsChanged()
        #expect(manager.lifetimeOfferToPresent == nil)
        let yearly = try #require(manager.yearlyOfferToPresent)
        #expect(yearly.plan == .yearly)
        #expect(PaywallCopy.yearlyBadge(for: yearly) != nil)
        #expect(PaywallCopy.yearlyCaption(for: yearly).hasPrefix("Until January 6\n"))
    }

    @Test func aProductTheAppStoreDoesNotSellChangesNothing() async {
        let world = World()
        world.offer = Self.offer()
        let campaign = world.campaign()
        #expect(await campaign.refresh() == false)
        #expect(campaign.offer == nil)
    }

    @Test func theLastWordWinsWhenACampaignChangesWhileItsProductLoads() async {
        let world = World()
        world.sold = [Self.shelf: 24, "second": 20]
        world.offer = Self.offer()
        world.whileLoading = { world.offer = Self.offer("second", price: 20) }
        let campaign = world.campaign()
        #expect(await campaign.refresh())
        #expect(campaign.offer?.storeProduct.id == "second")
        #expect(await campaign.refresh() == false)
    }

    @Test func aDiscountedLifetimeIsNeverFollowedByYearlyAfterACancel() async throws {
        let world = World()
        world.sold = [Self.shelf: 24]
        world.offer = Self.offer()
        let manager = await manager(world.campaign())
        await manager.campaignsChanged()
        let lifetime = try #require(manager.lifetimeOfferToPresent)
        #expect(lifetime.isDiscounted)
        #expect(manager.cheaperPlan(afterCancelling: lifetime) == nil)
    }

    @Test func noOfferSpeaksBeforeTheFreeDaysHaveStarted() async {
        let campaign = World().campaign()
        #expect(await manager(campaign).welcomesOffers == false)
        #expect(await manager(campaign, trialEnded: true).welcomesOffers)
    }

    @Test func thePlanACampaignLowersOpensSelectedUntilThePersonPicks() {
        let lifetime = PurchaseOffer(plan: .lifetime, storeProduct: Self.product("lifetime", 40))
        let yearly = PurchaseOffer(plan: .yearly, storeProduct: Self.product("yearly", 15))
        let lowered = PurchaseOffer(
            plan: .yearly, storeProduct: Self.product(Self.shelf, 9),
            campaign: Self.offer(insteadOf: FlaccyProducts.yearly, price: 9, regular: 15)
        )
        #if !os(tvOS)
        let picker = PlanPickerView()
        picker.configure(offers: [lifetime, yearly], welcomeBackEnds: nil)
        #expect(picker.selectedPlan == .lifetime)
        picker.configure(offers: [lifetime, lowered], welcomeBackEnds: nil)
        #expect(picker.selectedOffer == lowered)
        picker.choose(.lifetime)
        picker.configure(offers: [lifetime, lowered], welcomeBackEnds: nil)
        #expect(picker.selectedPlan == .lifetime)
        #endif
    }
}

private final class FixedTrialDates: TrialDateStoring {
    private var dates: [TrialClock.Account: Date] = [:]

    func lookup(_ account: TrialClock.Account) -> TrialClock.Lookup {
        dates[account].map(TrialClock.Lookup.found) ?? .absent
    }

    func stampIfAbsent(_ date: Date, for account: TrialClock.Account) {
        dates[account] = dates[account] ?? date
    }
}
