import UIKit

extension UIViewController {

    /// Dresses the bars for a page that is dark in every appearance: the navigation bar over it, and the tab bar and the
    /// small player under it. They go by the phone's appearance and not by the page's, so in light mode the title would
    /// be black over the dark page. Call with `true` from `viewWillAppear` and with `false` from `viewWillDisappear`.
    func setBarsDark(_ dark: Bool) {
        guard let bars = dark ? DarkPageBars(around: self) : barsOfDarkPages.object(forKey: self) else { return }
        barsOfDarkPages.setObject(dark ? bars : nil, forKey: self)
        bars.navigationBar?.overrideUserInterfaceStyle = dark ? .dark : .unspecified
        bars.tabs?.keepBarsDark(dark, for: self)
    }
}

/// The bars one dark page dressed. A page popped without an animation has already left its navigation controller when it
/// hears that it goes, so it could not find them any more, and the light page below kept white buttons on white.
private final class DarkPageBars {

    private(set) weak var navigationBar: UINavigationBar?
    private(set) weak var tabs: AppTabBarController?

    init(around page: UIViewController) {
        navigationBar = page.navigationController?.navigationBar
        tabs = page.tabBarController as? AppTabBarController
    }
}

@MainActor private let barsOfDarkPages = NSMapTable<UIViewController, DarkPageBars>.weakToStrongObjects()
