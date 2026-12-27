import AppKit

/// The way to the App Store's own page of a person's subscriptions, where a plan is changed and a renewal turned off.
enum SubscriptionDoor {

    static func open() {
        guard let url = URL(string: "https://apps.apple.com/account/subscriptions") else { return }
        NSWorkspace.shared.open(url)
    }

    /// Says after Lifetime was bought from Monthly that the month still renews, and opens the page that ends it.
    static func sayRenewalGoesOn(in window: NSWindow) {
        let alert = NSAlert()
        alert.messageText = String(localized: "You own Flaccy. Thank you.")
        alert.informativeText = PaywallCopy.renewalToTurnOff
        alert.addButton(withTitle: String(localized: "Manage Subscription"))
        alert.addButton(withTitle: String(localized: "Not Now"))
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { open() }
        }
    }
}
