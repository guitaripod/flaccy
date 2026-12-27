import MidgarCore
import StoreKit
import UIKit

/// The way to the App Store's own page of a person's subscriptions, where a plan is changed and a renewal turned off.
enum SubscriptionDoor {

    static func open(in scene: UIWindowScene?) {
        guard let scene else { return }
        Task {
            do {
                try await AppStore.showManageSubscriptions(in: scene)
            } catch {
                MidgarLog.error("Manage subscriptions sheet failed: \(error.localizedDescription)", category: .purchases)
            }
        }
    }

    /// Says after Lifetime was bought from Monthly that the month still renews, and opens the page that ends it.
    static func sayRenewalGoesOn(from presenter: UIViewController) {
        let alert = UIAlertController(
            title: String(localized: "You own Flaccy. Thank you."), message: PaywallCopy.renewalToTurnOff, preferredStyle: .alert
        )
        let manage = UIAlertAction(title: String(localized: "Manage Subscription"), style: .default) { [weak presenter] _ in
            open(in: presenter?.view.window?.windowScene)
        }
        alert.addAction(manage)
        alert.addAction(UIAlertAction(title: String(localized: "Not Now"), style: .cancel))
        alert.preferredAction = manage
        presenter.present(alert, animated: true)
    }
}
