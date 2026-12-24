#if DEBUG
import Foundation
import MidgarCommerce

/// Flaccy's three products at a storefront's prices, for a Debug launch with `--posed-prices`. Started outside Xcode, a
/// simulator has no App Store to ask, so every paywall photographed there shows a dash where its prices belong and
/// nobody sees that a price leaves the name of its plan no room. The amounts are the storefronts' own of 2026-12-24.
enum PosedPrices {

    static var areAskedFor: Bool { CommandLine.arguments.contains("--posed-prices") }

    /// What the storefront of a region sells. One whose currency is not listed sells in dollars, as Iceland's does.
    static func products(in locale: Locale = .current) -> [StoreProduct] {
        let local = locale.currency?.identifier ?? dollars
        let currency = hundredths[local] == nil ? dollars : local
        guard let prices = hundredths[currency] else { return [] }
        return [
            product(FlaccyProducts.yearly, prices.yearly, currency, locale),
            product(FlaccyProducts.lifetime, prices.lifetime, currency, locale),
            product(FlaccyProducts.welcomeLifetime, prices.welcomeBack, currency, locale),
        ]
    }

    private static func product(_ id: String, _ hundredths: Int, _ currency: String, _ locale: Locale) -> StoreProduct {
        let price = Decimal(hundredths) / 100
        return StoreProduct(
            id: id,
            displayName: id,
            description: "",
            displayPrice: price.formatted(.currency(code: currency).locale(locale)),
            price: price,
            currencyCode: currency,
            priceLocale: locale
        )
    }

    private static let dollars = "USD"

    private static let hundredths: [String: (yearly: Int, lifetime: Int, welcomeBack: Int)] = [
        dollars: (14_99, 34_99, 19_99),
        "BRL": (99_90, 229_90, 129_90),
        "CNY": (98_00, 228_00, 148_00),
        "DKK": (129_00, 299_00, 179_00),
        "EUR": (17_99, 39_99, 22_99),
        "GBP": (14_99, 34_99, 19_99),
        "IDR": (299_000_00, 699_000_00, 399_000_00),
        "JPY": (2_500_00, 6_000_00, 3_000_00),
        "KRW": (25_000_00, 55_000_00, 33_000_00),
        "NOK": (199_00, 449_00, 249_00),
        "PLN": (69_99, 149_99, 99_99),
        "RUB": (1_290_00, 2_990_00, 1_790_00),
        "SAR": (59_99, 149_99, 89_99),
        "SEK": (199_00, 499_00, 249_00),
        "THB": (499_00, 1_290_00, 699_00),
        "TRY": (799_99, 1_999_99, 1_299_99),
        "TWD": (490_00, 1_190_00, 690_00),
        "VND": (499_000_00, 999_000_00, 599_000_00),
    ]
}
#endif
