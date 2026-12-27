#if DEBUG
import Foundation
import MidgarCommerce

/// Flaccy's products at a storefront's prices, for a Debug launch with `--posed-prices`. Started outside Xcode, a
/// simulator has no App Store to ask, so every paywall photographed there shows a dash where its prices belong and
/// nobody sees that a price leaves the name of its plan no room. The amounts are the storefronts' own at the prices of
/// D86.
enum PosedPrices {

    static var areAskedFor: Bool { CommandLine.arguments.contains("--posed-prices") }

    /// What the storefront of a region sells. One whose currency is not listed sells in dollars, as Iceland's does.
    static func products(in locale: Locale = .current) -> [StoreProduct] {
        let local = locale.currency?.identifier ?? dollars
        let currency = hundredths[local] == nil ? dollars : local
        guard let prices = hundredths[currency] else { return [] }
        return [
            product(FlaccyProducts.universalMonthly, prices.monthly, currency, locale),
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

    private static let hundredths: [String: (monthly: Int, yearly: Int, lifetime: Int, welcomeBack: Int)] = [
        dollars: (5_99, 24_99, 44_99, 29_99),
        "BRL": (39_90, 149_90, 299_90, 199_90),
        "CNY": (38_00, 168_00, 298_00, 198_00),
        "DKK": (49_00, 199_00, 399_00, 249_00),
        "EUR": (6_99, 29_99, 49_99, 34_99),
        "GBP": (5_99, 24_99, 44_99, 29_99),
        "IDR": (119_000_00, 499_000_00, 899_000_00, 599_000_00),
        "JPY": (1_000_00, 4_000_00, 7_000_00, 5_000_00),
        "KRW": (9_900_00, 44_000_00, 77_000_00, 49_000_00),
        "NOK": (79_00, 299_00, 599_00, 399_00),
        "PLN": (29_99, 99_99, 199_99, 129_99),
        "RUB": (499_00, 2_290_00, 3_990_00, 2_490_00),
        "SAR": (24_99, 99_99, 199_99, 129_99),
        "SEK": (79_00, 299_00, 599_00, 399_00),
        "THB": (199_00, 999_00, 1_490_00, 999_00),
        "TRY": (399_99, 1_499_99, 2_999_99, 1_999_99),
        "TWD": (190_00, 790_00, 1_490_00, 990_00),
        "VND": (199_000_00, 799_000_00, 1_299_000_00, 999_000_00),
    ]
}
#endif
