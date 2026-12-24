import UIKit

extension UIViewController {

    /// Dresses the bars for a page that is dark in every appearance: the navigation bar over it, and the tab bar and the
    /// small player under it. They go by the phone's appearance and not by the page's, so in light mode the title would
    /// be black over the dark page. Call with `true` from `viewWillAppear` and with `false` from `viewWillDisappear`.
    func setBarsDark(_ dark: Bool) {
        guard let bars = dark ? DarkPageBars(around: self) : barsOfDarkPages.object(forKey: self) else { return }
        if dark { barsOfDarkPages.setObject(bars, forKey: self) } else { barsOfDarkPages.removeObject(forKey: self) }
        bars.dressNavigationBar()
        bars.tabs?.keepBarsDark(dark, for: self)
    }

    /// Whether this page is the one its stack shows, or is about to show. A page taken off it is not.
    var isOnTopOfItsStack: Bool { navigationController?.topViewController === self }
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

    /// Dark for as long as any dark page still counts this bar as its own.
    func dressNavigationBar() {
        let pages = barsOfDarkPages.keyEnumerator().allObjects.compactMap { $0 as? UIViewController }
        let isClaimed = pages.contains { barsOfDarkPages.object(forKey: $0)?.navigationBar === navigationBar }
        navigationBar?.overrideUserInterfaceStyle = isClaimed ? .dark : .unspecified
    }
}

@MainActor private let barsOfDarkPages = NSMapTable<UIViewController, DarkPageBars>.weakToStrongObjects()
