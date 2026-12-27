import StoreKit

/// Asks StoreKit whether one of Flaccy's subscriptions will be charged for again. It only reads: `MidgarStore` buys and
/// finishes every transaction.
nonisolated enum SubscriptionRenewal {

    static func isComing() async -> Bool {
        for id in [FlaccyProducts.universalMonthly, FlaccyProducts.yearly] {
            guard case .verified(let latest)? = await Transaction.latest(for: id), latest.revocationDate == nil,
                  let status = await latest.subscriptionStatus, status.state == .subscribed || status.state == .inGracePeriod,
                  case .verified(let renewal) = status.renewalInfo, renewal.willAutoRenew
            else { continue }
            return true
        }
        return false
    }
}
