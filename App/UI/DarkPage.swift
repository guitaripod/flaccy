import UIKit

extension UIViewController {

    /// Dresses the navigation bar for a page that is dark in every appearance. The bar goes by the phone's appearance
    /// and not by the page's, so in light mode it would set a black title over the dark page. Call with `true` from
    /// `viewWillAppear` and with `false` from `viewWillDisappear`.
    func setNavigationBarDark(_ dark: Bool) {
        let bar = navigationController?.navigationBar ?? darkenedBars.object(forKey: self)
        bar?.overrideUserInterfaceStyle = dark ? .dark : .unspecified
        darkenedBars.setObject(dark ? bar : nil, forKey: self)
    }
}

/// The bar each dark page dressed. A page popped without an animation has already left its navigation controller when it
/// hears that it goes, so it could not find the bar any more, and the light page below kept white buttons on white.
@MainActor private let darkenedBars = NSMapTable<UIViewController, UINavigationBar>.weakToWeakObjects()
