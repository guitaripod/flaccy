import FlaccyCore
import UIKit

/// The library's places along the top of the screen. tvOS 18 shows seven tabs and drops the rest without a word, so an eighth
/// place has to open from one of these, as the songs do from the albums.
final class TVTabController: UITabBarController {

    private lazy var player = TVPlayerViewController(isPlace: true)
    private let settings = TVSettingsViewController()
    /// Whether the focus still belongs on the page that opens first, which it does until it has been there or moved along the bar.
    private var leadsToPage = true
    private var leadsToTabs = false

    /// Whether these titles fit in the bar with the two symbols after them. The system cuts a longer bar at its end and shows the
    /// rest only as the focus moves there, which would hide the way to Settings in the longer languages.
    private static func fit(_ titles: [String]) -> Bool {
        let font = UIFont.systemFont(ofSize: 26, weight: .semibold)
        return titles.reduce(0) { $0 + ($1 as NSString).size(withAttributes: [.font: font]).width } < 645
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let appearance = UITabBarAppearance()
        appearance.configureWithDefaultBackground()
        tabBar.standardAppearance = appearance
        let titles = [
            HomeCopy.home, String(localized: "Albums"), String(localized: "Artists"), String(localized: "Playlists"),
            String(localized: "Now Playing"),
        ]
        let places: [(page: UIViewController, title: String, symbol: String?)] = [
            (TVHomeViewController(), titles[0], nil),
            (TVAlbumsViewController(), titles[1], nil),
            (TVArtistsViewController(), titles[2], nil),
            (TVPlaylistsViewController(), titles[3], nil),
            (player, titles[4], Self.fit(titles) ? nil : "waveform"),
            (TVSearchPage(), String(localized: "Search"), "magnifyingglass"),
            (settings, HomeCopy.settings, "gearshape"),
        ]
        viewControllers = places.map { place in
            let image = place.symbol.flatMap { UIImage(systemName: $0) }
            place.page.tabBarItem = UITabBarItem(title: image == nil ? place.title : nil, image: image, selectedImage: nil)
            place.page.tabBarItem.accessibilityLabel = place.title
            return place.page
        }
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
        selectedViewController = settings
    }
}
