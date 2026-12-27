import Foundation
import MidgarCommerce
import MidgarCore
import StoreKit
import StoreKitTest
import Testing
import UIKit

#if os(tvOS)
@testable import Flaccy
#else
@testable import flaccy
#endif

/// Buys every plan through `PurchaseManager` on a `MidgarStore` with Flaccy's own configuration against
/// `Flaccy.storekit`, the file the scheme runs with, so the products, the welcome-back lifetime and the mapping from
/// the `pro` entitlement to a plan are checked together on a real StoreKit. StoreKit is process-wide, so the suite
/// runs serially. A test session signs its transactions with Xcode's local certificate, so the store never reports
/// them to the ledger; the ledger here is a stub that knows the Midgar ID, holds nothing and counts what arrives.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(2)))
struct PurchaseStoreKitTests {
    struct Harness {
        let store: MidgarStore
        let manager: PurchaseManager
        let session: SKTestSession
    }

    private static let configurationURL = Bundle(for: LedgerStub.self).url(forResource: "Flaccy", withExtension: "storekit")
        ?? URL(fileURLWithPath: "Flaccy.storekit")

    func makeHarness(configuration: URL = Self.configurationURL, campaign: PlanCampaign? = nil) async throws -> Harness {
        let session = try SKTestSession(contentsOf: configuration)
        session.resetToDefaultState()
        session.clearTransactions()
        try await Self.requireInControl(session)
        session.disableDialogs = true
        session.askToBuyEnabled = false
        LedgerStub.reset()
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-purchase-" + UUID().uuidString, isDirectory: true)
        let store = MidgarStore(
            configuration: FlaccyProducts.configuration(directory: directory),
            identity: StubIdentity(),
            http: LedgerStub.client()
        )
        return Harness(store: store, manager: PurchaseManager(store: store, campaign: campaign), session: session)
    }

    /// Thrown before any test buys anything, on a device whose StoreKit does not follow the test session.
    private struct TestSessionNotInControl: Error, CustomStringConvertible {
        let storefrontSeen: String?

        var description: String {
            "StoreKit on this device does not follow the test session (it reports the storefront \(storefrontSeen ?? "none")), "
                + "so a purchase here would reach the sandbox store and put a real purchase sheet on screen. Nothing was bought."
        }
    }

    private static let probeStorefront = "BTN"

    private static let probeProduct = "com.midgarcorp.flaccy.lifetime"

    /// A test session only stands in for the App Store when the device's StoreKit follows it. Where it does not, as on
    /// the iPad and iPhone running iOS 27 on 2026-11-20, the very same calls reach the sandbox store: real purchase
    /// sheets come up and the Apple Account's sandbox purchases change. So before a test may buy, a device is asked
    /// which storefront it sees and a simulator whether it sees the session's own purchase.
    private static func requireInControl(_ session: SKTestSession) async throws {
        #if targetEnvironment(simulator)
            try await requireSessionPurchaseSeen(session)
        #else
            try await requireProbeStorefrontSeen(session)
        #endif
    }

    /// On a device the session is moved to a storefront nobody here shops in and StoreKit is asked which one it sees;
    /// reading it shows nothing on screen.
    private static func requireProbeStorefrontSeen(_ session: SKTestSession) async throws {
        session.storefront = probeStorefront
        var seen: String?
        for _ in 0..<30 {
            seen = await Storefront.current?.countryCode
            if seen == probeStorefront { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        session.resetToDefaultState()
        guard seen == probeStorefront else { throw TestSessionNotInControl(storefrontSeen: seen) }
    }

    /// A simulator's StoreKit never reports the session's storefront (`Storefront.current` stayed USA for eight seconds
    /// on iOS 26.5, 27.0 and 27.1 on 2026-11-21), so there the session buys a product itself, which no store and no
    /// sheet is part of, and StoreKit is asked whether it holds a transaction made by Xcode. The purchase is cleared
    /// before any test runs. This holds on the first run after an install too, and what the app itself buys fails all the
    /// same: the session connects to StoreKit before it has saved its configuration, so StoreKit takes this process for
    /// a customer of the sandbox. The next run finds the configuration and passes.
    private static func requireSessionPurchaseSeen(_ session: SKTestSession) async throws {
        session.disableDialogs = true
        _ = try await session.buyProduct(identifier: probeProduct)
        var seen = false
        for _ in 0..<30 where !seen {
            for await result in Transaction.all where result.unsafePayloadValue.environment == .xcode { seen = true }
            if !seen { try await Task.sleep(for: .milliseconds(100)) }
        }
        session.clearTransactions()
        session.resetToDefaultState()
        guard seen else { throw TestSessionNotInControl(storefrontSeen: await Storefront.current?.countryCode) }
    }

    @Test func theConfigurationFileSellsExactlyWhatTheAppDoes() throws {
        let file = try JSONDecoder().decode(StoreKitFile.self, from: Data(contentsOf: Self.configurationURL))
        let sold = file.products.map(\.productID) + file.subscriptionGroups.flatMap(\.subscriptions).map(\.productID)

        #expect(Set(sold) == Set(FlaccyProducts.all))
    }

    @Test func theOffersAreEveryPlanWithTheWelcomeBackProductKept() async throws {
        let harness = try await makeHarness()

        let offers = await harness.manager.loadOffersIfNeeded()

        #expect(offers.map(\.plan) == [.yearly, .monthly, .lifetime])
        #expect(offers.map(\.storeProduct.id) == [FlaccyProducts.yearly, FlaccyProducts.universalMonthly, FlaccyProducts.lifetime])
        #expect(harness.manager.offersToPresent.map(\.plan) == [.lifetime, .yearly, .monthly])
        #expect(offers.allSatisfy { !$0.isWelcomeBack })
        #expect(harness.manager.lapsedOfferExists)
        let welcome = try #require(harness.manager.lapsedLifetimeOffer)
        #expect(welcome.storeProduct.id == FlaccyProducts.welcomeLifetime)
        #expect(welcome.isWelcomeBack)
        #expect(welcome.regularPrice == harness.manager.lifetimeOffer?.displayPrice)
        await harness.store.stop()
    }

    @Test func aWelcomeBackProductPricedLikeLifetimeIsNoOfferAndForgetsTheReminder() async throws {
        let configuration = try Self.configurationWithWelcomeBackAtLifetimePrice()
        defer { try? FileManager.default.removeItem(at: configuration) }
        let harness = try await makeHarness(configuration: configuration)

        let offers = await harness.manager.loadOffersIfNeeded()

        #expect(offers.map(\.plan) == [.yearly, .monthly, .lifetime])
        #expect(harness.manager.lapsedLifetimeOffer == nil)
        #expect(!harness.manager.lapsedOfferExists)
        await harness.store.stop()
    }

    @Test func aWelcomeBackPriceSwitchedOffIsForNobodyUntilItIsOnAgain() async throws {
        var isOff = true
        let campaign = PlanCampaign(current: { nil }, isOff: { $0 == PlanCampaign.welcomeBack && isOff }, product: { _ in nil })
        let harness = try await makeHarness(campaign: campaign)
        await harness.manager.campaignsChanged()
        await harness.manager.loadOffersIfNeeded()

        #expect(harness.manager.lapsedLifetimeOffer == nil)
        #expect(!harness.manager.lapsedOfferExists)

        isOff = false
        await harness.manager.campaignsChanged()
        #expect(harness.manager.lapsedLifetimeOffer != nil)
        #expect(harness.manager.lapsedOfferExists)
        await harness.store.stop()
    }

    @Test(arguments: [PurchasePlan.monthly, .yearly, .lifetime])
    func eachPlanUnlocksAsItselfAndCarriesTheMidgarID(_ plan: PurchasePlan) async throws {
        let harness = try await makeHarness()
        await harness.manager.refresh()
        #expect(!harness.manager.state.isPurchased)
        #expect(harness.manager.hasLoadedEntitlements)

        let outcome = try await buy(plan, with: harness.manager)

        #expect(outcome == .purchased)
        #expect(harness.manager.state == .purchased(plan))
        let productID = switch plan {
        case .monthly: FlaccyProducts.universalMonthly
        case .yearly: FlaccyProducts.yearly
        case .lifetime: FlaccyProducts.lifetime
        }
        guard case .verified(let transaction)? = await Transaction.latest(for: productID) else {
            Issue.record("no verified transaction for \(productID)")
            return
        }
        #expect(transaction.appAccountToken == UUID(uuidString: StubIdentity.midgarID))
        #expect(LedgerStub.reportCount == 0)
        await harness.store.stop()
    }

    @Test func lifetimeWinsOverARunningYearlySubscription() async throws {
        let harness = try await makeHarness()
        _ = try await buy(.yearly, with: harness.manager)
        _ = try await buy(.lifetime, with: harness.manager)

        #expect(await eventually { await Self.lifetimeHasWon(for: harness.manager) })
        await harness.store.stop()
    }

    @Test func aMonthChangedForAYearIsPaidByTheYearAtOnce() async throws {
        let harness = try await makeHarness()
        _ = try await buy(.monthly, with: harness.manager)
        #expect(harness.manager.offersToPresent.map(\.plan) == [.lifetime, .yearly])

        _ = try await buy(.yearly, with: harness.manager)

        #expect(await eventually {
            await harness.manager.refresh()
            return harness.manager.state == .purchased(.yearly)
        })
        #expect(!harness.manager.renewsBesideLifetime)
        await harness.store.stop()
    }

    @Test func lifetimeBoughtFromAMonthSaysTheMonthRenewsUntilItIsTurnedOff() async throws {
        let harness = try await makeHarness()
        _ = try await buy(.monthly, with: harness.manager)
        let month = try #require(harness.session.allTransactions().first)
        _ = try await buy(.lifetime, with: harness.manager)

        #expect(await eventually { await Self.lifetimeHasWon(for: harness.manager) && harness.manager.renewsBesideLifetime })

        try harness.session.disableAutoRenewForTransaction(identifier: UInt(month.identifier))
        #expect(await eventually {
            await harness.manager.refresh()
            return !harness.manager.renewsBesideLifetime
        })
        await harness.store.stop()
    }

    @Test func aPurchaseMadeBeforeTheStoreIsFoundAtLaunchAndByRestore() async throws {
        let harness = try await makeHarness()
        try harness.session.buyProduct(productIdentifier: FlaccyProducts.lifetime)
        #expect(await eventually { await Self.isEntitled(to: FlaccyProducts.lifetime) })
        let relaunched = PurchaseManager(store: harness.store)

        await relaunched.refresh()
        #expect(relaunched.state == .purchased(.lifetime))
        #expect(await relaunched.restore() == .restored)
        await harness.store.stop()
    }

    @Test func aRefundedLifetimeTakesPlaybackAway() async throws {
        let harness = try await makeHarness()
        _ = try await buy(.lifetime, with: harness.manager)
        let transaction = try #require(harness.session.allTransactions().first)

        try harness.session.refundTransaction(identifier: UInt(transaction.identifier))

        #expect(await eventually {
            await harness.manager.refresh()
            return !harness.manager.state.isPurchased
        })
        await harness.store.stop()
    }

    @Test func aRestoreWithNothingBoughtSaysSo() async throws {
        let harness = try await makeHarness()

        #expect(await harness.manager.restore() == .nothingToRestore)
        await harness.store.stop()
    }

    @Test func storeFailuresBecomeSentencesAndACancelIsNotOne() {
        #expect(PurchaseFailure(.storeKit("StoreKitError.networkError(NSURLErrorDomain -1009)")) == .unreachable)
        #expect(PurchaseFailure(.storeKit("StoreKitError.notAvailableInStorefront")) == .notAvailableInStorefront)
        #expect(PurchaseFailure(.unknownProduct(FlaccyProducts.lifetime)) == .notAvailableInStorefront)
        #expect(PurchaseFailure(.unverifiedTransaction(productID: FlaccyProducts.lifetime)) == .unverified)
        #expect(PurchaseFailure(.storeKit("StoreKitError.systemError")) == .other)
        #expect(PurchaseFailure.isCancellation(.storeKit("StoreKitError.userCancelled")))
        #expect(!PurchaseFailure.isCancellation(.unverifiedTransaction(productID: FlaccyProducts.lifetime)))
        #expect([PurchaseFailure.unreachable, .notAvailableInStorefront, .unverified, .other].allSatisfy {
            !($0.errorDescription ?? "").isEmpty
        })
    }

    /// `Flaccy.storekit` with the welcome-back lifetime at Lifetime's price, as App Store Connect holds it for the
    /// 30 days after Lifetime's price goes up, written to a temporary file.
    private static func configurationWithWelcomeBackAtLifetimePrice() throws -> URL {
        let data = try Data(contentsOf: configurationURL)
        var root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var products = try #require(root["products"] as? [[String: Any]])
        let lifetimePrice = try #require(products.first { $0["productID"] as? String == FlaccyProducts.lifetime }?["displayPrice"])
        let welcome = try #require(products.firstIndex { $0["productID"] as? String == FlaccyProducts.welcomeLifetime })
        products[welcome]["displayPrice"] = lifetimePrice
        root["products"] = products
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-welcome-at-lifetime-" + UUID().uuidString)
            .appendingPathExtension("storekit")
        try JSONSerialization.data(withJSONObject: root).write(to: url)
        return url
    }

    /// Buys `plan` with the confirmation anchored to the host app's window scene, as the paywall does. A scene-less
    /// purchase in the test host never completes, because StoreKit finds no window to confirm in.
    private func buy(_ plan: PurchasePlan, with manager: PurchaseManager) async throws -> PurchaseManager.PurchaseOutcome {
        let offers = await manager.loadOffersIfNeeded()
        let offer = try #require(offers.first { $0.plan == plan })
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        return try await manager.purchase(offer, confirmIn: scene)
    }

    /// Polls `condition` until it holds or `timeout` passes, for the StoreKit changes that reach the store a moment
    /// after the session makes them.
    /// Whether StoreKit lists `productID` among the current entitlements yet: a test session's purchase reaches them a
    /// moment after `buyProduct` returns, so a store that looks at once can miss a purchase that is already made.
    private static func isEntitled(to productID: String) async -> Bool {
        for await result in Transaction.currentEntitlements where result.unsafePayloadValue.productID == productID {
            return true
        }
        return false
    }

    /// On an iPad running iOS 27 the entitlements read right after the second purchase returned still named Yearly, and
    /// the Lifetime one followed a moment later, as it reaches the running app through the store's events. So the
    /// store is read again until it has it.
    private static func lifetimeHasWon(for manager: PurchaseManager) async -> Bool {
        await manager.refresh()
        return manager.state == .purchased(.lifetime)
    }

    func eventually(timeout: Duration = .seconds(10), _ condition: () async -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return await condition()
    }
}

/// The parts of a StoreKit configuration file the product check reads.
private nonisolated struct StoreKitFile: Decodable {
    struct Item: Decodable {
        let productID: String
    }

    struct Group: Decodable {
        let subscriptions: [Item]
    }

    let products: [Item]
    let subscriptionGroups: [Group]
}

/// A Midgar ID that is always there, in the UUID form `appAccountToken` takes.
private nonisolated struct StubIdentity: MidgarStoreIdentity {
    static let midgarID = "3B7E2A10-5C4D-4E6F-9A81-2D3C4B5A6F70"

    var midgarId: String {
        get async throws { Self.midgarID }
    }
}

/// The ledger the store talks to in these tests: it answers the entitlements query with nothing for the stub Midgar
/// ID and counts transaction reports. The lock guards the counter, which is what makes the unchecked conformance sound.
private nonisolated final class LedgerStub: URLProtocol, @unchecked Sendable {
    private static let host = "ledger.flaccy-tests.invalid"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var reports = 0

    static var reportCount: Int { lock.withLock { reports } }

    static func reset() {
        lock.withLock { reports = 0 }
    }

    static func client() -> MidgarHTTPClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LedgerStub.self]
        return MidgarHTTPClient(configuration: MidgarHTTPConfiguration(
            baseURL: URL(string: "https://\(host)")!,
            appID: FlaccyMidgar.appID,
            session: URLSession(configuration: configuration),
            timeout: 5
        ))
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == host
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let (status, body) = Self.answer(method: request.httpMethod ?? "GET", path: url.path)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func answer(method: String, path: String) -> (Int, String) {
        switch (method, path) {
        case ("POST", "/v1/ledger/transactions"):
            lock.withLock { reports += 1 }
            return (200, #"{"ok":true}"#)
        case ("GET", "/v1/ledger/entitlements"):
            let now = Int(Date().timeIntervalSince1970 * 1000)
            return (200, #"{"midgarId":"\#(StubIdentity.midgarID)","environment":"Sandbox","serverTime":\#(now),"entitlements":[]}"#)
        default:
            return (404, "{}")
        }
    }
}
