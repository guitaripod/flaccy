import Foundation
import MidgarCommerce
import MidgarCore
import MidgarOffers
import MidgarOffersUI

/// The plan a campaign sells for less right now, as the product the paywall buys, and whether the welcome-back price
/// has been switched off. Both come from `MidgarOffers`, which has already checked that the App Store sells the product
/// here for less than the plan, and that the person has no Pro yet.
final class PlanCampaign {

    /// What the registry calls the welcome-back price, the one discount in Flaccy's own code.
    static let welcomeBack = "welcome-back"

    private(set) var offer: PurchaseOffer?
    private(set) var welcomeBackIsOff = false

    private let current: () -> MidgarPlanOffer?
    private let isOff: (String) -> Bool
    private let product: (String) async -> StoreProduct?

    init(
        current: @escaping () -> MidgarPlanOffer?, isOff: @escaping (String) -> Bool, product: @escaping (String) async -> StoreProduct?
    ) {
        self.current = current
        self.isOff = isOff
        self.product = product
    }

    /// The campaign of the app's own offers, sold by its own store.
    convenience init(store: MidgarStore?) {
        self.init(
            current: { MidgarPlanOffer(MidgarOffers.shared?.offer(at: .paywall), among: [FlaccyProducts.lifetime, FlaccyProducts.yearly]) },
            isOff: { MidgarOffers.shared?.isOff($0) ?? false },
            product: { id in
                #if DEBUG
                if PosedPrices.areAskedFor { return PosedPrices.products().first { $0.id == id } }
                #endif
                do {
                    return try await store?.products([id]).first
                } catch {
                    MidgarLog.error("The campaign's product did not load: \(error)", category: .purchases)
                    return nil
                }
            }
        )
    }

    /// Reads the offers again and says whether anything changed. An offer that changes while its product loads is read
    /// once more, so the last word always wins.
    func refresh() async -> Bool {
        let before = (offer, welcomeBackIsOff)
        welcomeBackIsOff = isOff(Self.welcomeBack)
        var wanted = current()
        while wanted != offer?.campaign {
            let found = await load(wanted)
            let now = current()
            guard now == wanted else {
                wanted = now
                continue
            }
            offer = found
            break
        }
        return before != (offer, welcomeBackIsOff)
    }

    private func load(_ wanted: MidgarPlanOffer?) async -> PurchaseOffer? {
        guard let wanted, let product = await product(wanted.productID) else { return nil }
        let plan: PurchasePlan = wanted.insteadOf == FlaccyProducts.yearly ? .yearly : .lifetime
        MidgarLog.info("A campaign sells \(plan.rawValue) as \(wanted.productID) for \(product.displayPrice)", category: .purchases)
        return PurchaseOffer(plan: plan, storeProduct: product, campaign: wanted)
    }

    /// Says that the campaign's price is on the paywall, if one of `offers` carries it.
    static func noteShown(_ offers: [PurchaseOffer]) {
        guard offers.contains(where: { $0.campaign != nil }), let shared = MidgarOffers.shared, let offer = shared.offer(at: .paywall)
        else { return }
        shared.didShow(offer, at: .paywall)
    }
}
