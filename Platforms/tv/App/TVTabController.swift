import FlaccyCore
import UIKit

/// The library's places along the top of the screen.
final class TVTabController: UITabBarController {

    private lazy var player = TVPlayerViewController(isPlace: true)
    /// Whether the focus still belongs on the page that opens first, which it does until it has been there or moved along the bar.
    private var leadsToPage = true
    private var leadsToTabs = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let appearance = UITabBarAppearance()
        appearance.configureWithDefaultBackground()
        tabBar.standardAppearance = appearance
        let places: [(UIViewController, String?, String?)] = [
            (TVHomeViewController(), HomeCopy.home, nil),
            (TVAlbumsViewController(), String(localized: "Albums"), nil),
            (TVArtistsViewController(), String(localized: "Artists"), nil),
            (TVPlaylistsViewController(), String(localized: "Playlists"), nil),
            (TVSongsViewController(), String(localized: "Songs"), nil),
            (player, String(localized: "Now Playing"), nil),
            (TVSearchPage(), nil, "magnifyingglass"),
            (TVSettingsViewController(), nil, "gearshape"),
        ]
        viewControllers = places.map { page, title, symbol in
            page.tabBarItem = UITabBarItem(title: title, image: symbol.flatMap { UIImage(systemName: $0) }, selectedImage: nil)
            return page
        }
        viewControllers?[6].tabBarItem.accessibilityLabel = String(localized: "Search")
        viewControllers?[7].tabBarItem.accessibilityLabel = HomeCopy.settings
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        focusOnPage()
    }

    /// Moves the focus from the bar down to the page once that has filled itself, unless the person has gone somewhere meanwhile.
    func focusOnPage() {
        guard leadsToPage, presentedViewController == nil, navigationController?.topViewController === self else { return }
        view.layoutIfNeeded()
        UIFocusSystem.focusSystem(for: view)?.requestFocusUpdate(to: self)
    }

    /// Moves the focus up to the bar, for a page the system finds no way out of.
    func focusOnTabs() {
        leadsToTabs = true
        Task {
            UIFocusSystem.focusSystem(for: view)?.requestFocusUpdate(to: self)
        }
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        if leadsToTabs { return [tabBar] }
        guard leadsToPage, let selectedViewController else { return super.preferredFocusEnvironments }
        return [selectedViewController, tabBar]
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        leadsToTabs = false
        guard let next = context.nextFocusedView, next.isDescendant(of: view) else { return }
        if !next.isDescendant(of: tabBar) || context.previouslyFocusedView?.isDescendant(of: tabBar) == true { leadsToPage = false }
    }

    func noteActivity() -> Bool {
        selectedViewController === player ? player.noteActivity() : false
    }

    /// Opens Settings, for a notice that leads there.
    func showSettings() {
        selectedIndex = 7
    }
}
