import Foundation

/// Price arithmetic the paywalls quote, done on the store's decimals and never
/// on the localized strings, so every client rounds the same way.
public enum PaywallPricing {

    /// ceil(lifetime ÷ yearly), the number of yearly renewals a lifetime unlock
    /// costs less than. Nil when there is no yearly price to divide by, and nil
    /// under two because "less than 1 year of Yearly" would read as an argument
    /// against Lifetime.
    public static func yearsOfYearly(lifetime: Decimal, yearly: Decimal) -> Int? {
        guard yearly > 0 else { return nil }
        var ratio = lifetime / yearly
        var rounded = Decimal()
        NSDecimalRound(&rounded, &ratio, 0, .up)
        let years = NSDecimalNumber(decimal: rounded).intValue
        return years >= 2 ? years : nil
    }

    /// Whether to offer Yearly, once, to someone who just backed out of Lifetime at Apple's sheet. Only the full
    /// Lifetime price earns it: a welcome-back or a campaign's price is already the lower one, and Yearly on top of it
    /// would stack a second discount. Never when Yearly would not cost less, after it has been offered once, or to someone who
    /// already owns Pro.
    public static func offersYearlyAfterCancel(
        cancelledLifetime: Bool,
        isDiscounted: Bool,
        cancelledPrice: Decimal,
        yearlyPrice: Decimal?,
        alreadyOffered: Bool,
        ownsPro: Bool
    ) -> Bool {
        guard cancelledLifetime, !isDiscounted, !alreadyOffered, !ownsPro, let yearlyPrice else { return false }
        return yearlyPrice > 0 && yearlyPrice < cancelledPrice
    }
}
