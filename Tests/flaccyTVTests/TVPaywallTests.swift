import Foundation
import MidgarCommerce
@testable import MidgarOffersUI
import StoreKit
import StoreKitTest
import Testing
import UIKit

@testable import Flaccy

extension PurchaseStoreKitTests {

    /// Buys on the Apple TV's own paywall, the way a person does it: every press goes to the button on the page, against
    /// `Flaccy.storekit` instead of the App Store. It lives inside the other purchase suite because StoreKit is process-wide
    /// and the two may not run side by side.
    @MainActor
    @Suite(.serialized, .timeLimit(.minutes(2)))
    struct TVPaywallTests {

        private let store = PurchaseStoreKitTests()

        private func openPaywall(selling harness: Harness) async throws -> (page: TVPaywallViewController, window: UIWindow) {
            harness.manager.start()
            await harness.manager.refresh()
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            let page = TVPaywallViewController(manager: harness.manager)
            window.rootViewController = UIViewController()
            window.makeKeyAndVisible()
            window.rootViewController?.present(page, animated: false)
            #expect(await store.eventually { page.view.window != nil && page.view.all(TVPlanCard.self).first?.isHidden == false })
            return (page, window)
        }

        private func close(_ window: UIWindow, _ harness: Harness) async {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
            await harness.store.stop()
        }

        private func press(_ name: String, on page: UIViewController) throws {
            let button = try #require(page.view.all(UIControl.self).first { ($0.accessibilityLabel ?? "").hasPrefix(name) || ($0 as? UIButton)?.configuration?.title == name })
            #expect(button.isEnabled)
            button.sendActions(for: .primaryActionTriggered)
        }

        private func alert(over page: UIViewController) -> UIAlertController? { page.presentedViewController as? UIAlertController }

        @Test(arguments: [("Lifetime", PurchasePlan.lifetime), ("Yearly", .yearly), ("Monthly", .monthly)])
        func eachPlanBuysItselfAndThePageLeaves(name: String, plan: PurchasePlan) async throws {
            let harness = try await store.makeHarness()
            let (page, window) = try await openPaywall(selling: harness)
            try await photograph(window, "tv-paywall")
            expectWholeWords(on: page)
            try press(name, on: page)
            #expect(await store.eventually { harness.manager.state == .purchased(plan) })
            #expect(await store.eventually { window.rootViewController?.presentedViewController == nil })
            await close(window, harness)
        }

        /// The welcome-back product stands in for the campaign's own, since the store file sells nothing else.
        @Test func aCampaignsPriceStandsBesideTheRegularOneAndIsWhatIsBought() async throws {
            let offer = MidgarPlanOffer(
                productID: FlaccyProducts.welcomeLifetime, insteadOf: FlaccyProducts.lifetime, price: 20, priceDisplay: "$20",
                regular: 35, regularDisplay: "$35", detail: "Until January 6"
            )
            let campaign = PlanCampaign(current: { offer }, isOff: { _ in false }, product: { id in
                StoreProduct(id: id, displayName: "", description: "", displayPrice: "$20", price: 20, currencyCode: "USD")
            })
            let harness = try await store.makeHarness(campaign: campaign)
            let (page, window) = try await openPaywall(selling: harness)
            await harness.manager.campaignsChanged()
            let card = try #require(page.view.all(TVPlanCard.self).first)
            #expect(await store.eventually { card.accessibilityLabel?.contains(offer.spokenRegularPrice) == true })
            #expect(page.view.all(UIButton.self).contains { $0.configuration?.title == MidgarPlanOffer.alreadyHaveIt })
            try await photograph(window, "tv-paywall-campaign")
            expectWholeWords(on: page)
            try press("Lifetime", on: page)
            #expect(await store.eventually { harness.manager.state == .purchased(.lifetime) })
            #expect(await Transaction.latest(for: FlaccyProducts.welcomeLifetime) != nil)
            await close(window, harness)
        }

        /// No plan is pressed flatter than its words need, and the first line of the page stays inside the screen's margin.
        private func expectWholeWords(on page: UIViewController) {
            page.view.layoutIfNeeded()
            for card in page.view.all(TVPlanCard.self) where !card.isHidden {
                let needed = card.systemLayoutSizeFitting(
                    CGSize(width: card.bounds.width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
                ).height
                #expect(card.bounds.height >= needed - 1, "\(card.accessibilityLabel ?? "")")
            }
            let top = page.view.all(UILabel.self).filter { !$0.isHidden }.map { $0.convert($0.bounds, to: page.view).minY }.min() ?? 0
            #expect(top >= TVMetrics.top - 1)
        }

        /// A picture of the page in the folder `MIDGAR_SNAPSHOT_DIR` names, for whoever wants to look.
        private func photograph(_ window: UIWindow, _ name: String) async throws {
            guard let folder = ProcessInfo.processInfo.environment["MIDGAR_SNAPSHOT_DIR"] else { return }
            try await Task.sleep(for: .seconds(1.5))
            let picture = UIGraphicsImageRenderer(bounds: window.bounds).pngData { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            try picture.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }

        @Test func aPurchaseThatWaitsForApprovalSaysSoAndUnlocksWhenItComes() async throws {
            let harness = try await store.makeHarness()
            harness.session.askToBuyEnabled = true
            let (page, window) = try await openPaywall(selling: harness)
            try press("Lifetime", on: page)
            #expect(await store.eventually { alert(over: page)?.title == "Purchase Pending" })
            #expect(!harness.manager.state.isPurchased)
            let waiting = try #require(harness.session.allTransactions().first)
            try harness.session.approveAskToBuyTransaction(identifier: waiting.identifier)
            #expect(await store.eventually { harness.manager.state == .purchased(.lifetime) })
            #expect(await store.eventually { window.rootViewController?.presentedViewController == nil })
            await close(window, harness)
        }

        @Test func backingOutOfLifetimeLeadsToYearlyOnceAndSaysNothingElse() async throws {
            UserDefaults.standard.removeObject(forKey: "flaccy.paywall.cheaperPlanOffered")
            let harness = try await store.makeHarness()
            let (page, window) = try await openPaywall(selling: harness)
            let cards = page.view.all(TVPlanCard.self)
            #expect(page.preferredFocusEnvironments.first === cards[0])
            try await harness.session.setSimulatedError(.generic(.userCancelled), forAPI: .purchase)
            try press("Lifetime", on: page)
            #expect(await store.eventually { page.preferredFocusEnvironments.first === cards[1] })
            #expect(page.presentedViewController == nil)
            #expect(!harness.manager.state.isPurchased)
            try await harness.session.setSimulatedError(nil, forAPI: .purchase)
            try press("Yearly", on: page)
            #expect(await store.eventually { harness.manager.state == .purchased(.yearly) })
            await close(window, harness)
        }

        @Test func aPurchaseThatFailsSaysWhyAndCanBeTriedAgain() async throws {
            let harness = try await store.makeHarness()
            let (page, window) = try await openPaywall(selling: harness)
            try await harness.session.setSimulatedError(.generic(.networkError(URLError(.notConnectedToInternet))), forAPI: .purchase)
            try press("Lifetime", on: page)
            #expect(await store.eventually { alert(over: page)?.title == "Purchase Failed" })
            #expect(!harness.manager.state.isPurchased)
            try await harness.session.setSimulatedError(nil, forAPI: .purchase)
            page.dismiss(animated: false)
            #expect(await store.eventually { page.presentedViewController == nil })
            try press("Lifetime", on: page)
            #expect(await store.eventually { harness.manager.state == .purchased(.lifetime) })
            await close(window, harness)
        }

        @Test func restoringSaysWhenThereIsNothingAndFindsAnEarlierPurchase() async throws {
            let harness = try await store.makeHarness()
            let (page, window) = try await openPaywall(selling: harness)
            try press("Restore Purchases", on: page)
            #expect(await store.eventually { alert(over: page)?.title == "Nothing to Restore" })
            page.dismiss(animated: false)
            #expect(await store.eventually { page.presentedViewController == nil })
            _ = try await harness.session.buyProduct(identifier: FlaccyProducts.lifetime)
            try press("Restore Purchases", on: page)
            #expect(await store.eventually { harness.manager.state == .purchased(.lifetime) })
            #expect(await store.eventually { window.rootViewController?.presentedViewController == nil })
            await close(window, harness)
        }

        @Test func plansThatDoNotLoadSaySoAndLoadWhenAskedAgain() async throws {
            let harness = try await store.makeHarness()
            try await harness.session.setSimulatedError(.generic(.networkError(URLError(.notConnectedToInternet))), forAPI: .loadProducts)
            await harness.manager.refresh()
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            let page = TVPaywallViewController(manager: harness.manager)
            window.rootViewController = page
            window.makeKeyAndVisible()
            #expect(await store.eventually { page.view.all(UIButton.self).contains { $0.configuration?.title == "Try Again" } })
            let hidden = page.view.all(TVPlanCard.self).filter(\.isHidden)
            #expect(hidden.count == 3)
            try await harness.session.setSimulatedError(nil, forAPI: .loadProducts)
            try press("Try Again", on: page)
            #expect(await store.eventually { page.view.all(TVPlanCard.self).allSatisfy { !$0.isHidden } })
            window.isHidden = true
            await harness.store.stop()
        }
    }
}

private extension UIView {

    /// Every view of a kind inside this one.
    func all<Kind: UIView>(_ kind: Kind.Type) -> [Kind] {
        subviews.flatMap { ($0 as? Kind).map { [$0] } ?? $0.all(kind) }
    }
}
