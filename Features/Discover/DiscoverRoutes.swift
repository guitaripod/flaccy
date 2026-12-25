#if DEBUG && os(iOS)
import MidgarCore
import UIKit

/// Puts one of Discover's screens up for a capture, by the name `FLACCY_ROUTE` or `FLACCY_WALK_END` gives it: `discover`,
/// `discover-album`, `discover-owned` (one marked as owned just then), `discover-wall`, `discover-filters`, `discover-search` and `discover-get-it`. What comes after a colon,
/// or `FLACCY_OF` beside a `FLACCY_ROUTE`, says of what: a family of music for the page, an album's title (the day's album
/// when there is none), `everything`, `decade 1970`, `artist Portishead` or a shelf's key for a wall, and the words of a
/// search. `FLACCY_SCROLL` then moves the screen down by a share of its length, and `FLACCY_SIDEBAR=0` puts the iPad's
/// sidebar away for the width of the window.
@MainActor
enum DiscoverRoutes {

    static func isRoute(_ screen: String) -> Bool {
        screen.hasPrefix("discover")
    }

    static func show(_ screen: String, _ value: String, in tabs: AppTabBarController) async {
        let page = tabs.discover
        tabs.show(.discover)
        if ProcessInfo.processInfo.environment["FLACCY_SIDEBAR"] == "0" { tabs.sidebar.isHidden = true }
        tabs.discoverNavigation.popToRootViewController(animated: false)
        page.loadViewIfNeeded()
        DiscoverStore.shared.open()
        await DiscoverStore.shared.settle()
        await pause(0.6)
        switch screen {
        case "discover-album", "discover-owned":
            guard let album = DiscoverDemo.album(value) else { return miss(screen, value) }
            let opened = DiscoverAlbumViewController(album)
            tabs.discoverNavigation.pushViewController(opened, animated: false)
            if screen == "discover-owned" {
                await pause(0.8)
                DiscoverActions(host: opened).own(album, true)
            }
        case "discover-get-it":
            guard let album = DiscoverDemo.album(value) else { return miss(screen, value) }
            let opened = DiscoverAlbumViewController(album)
            tabs.discoverNavigation.pushViewController(opened, animated: false)
            await pause(0.8)
            DiscoverActions(host: opened).get(album, from: nil)
        case "discover-wall", "discover-filters":
            guard let wall = DiscoverDemo.wall(value) else { return miss(screen, value) }
            let hung = DiscoverWallViewController(wall)
            tabs.discoverNavigation.pushViewController(hung, animated: false)
            await pause(0.8)
            if screen == "discover-filters" { hung.showFilterSheet() }
        case "discover-search":
            page.demoSearch(value.isEmpty ? "blue" : value)
        default:
            page.demoNarrow(to: DiscoverDemo.family(value))
        }
        await pause(1.2)
        scroll(tabs.discoverNavigation.topViewController)
        await pause(0.4)
        scroll(tabs.discoverNavigation.topViewController)
        MidgarLog.info("Discover: showing \(screen) \(value)", category: .general)
    }

    private static func miss(_ screen: String, _ value: String) {
        MidgarLog.error("Discover: nothing to show on \(screen) for \"\(value)\"", category: .general)
    }

    private static func scroll(_ screen: UIViewController?) {
        guard let share = ProcessInfo.processInfo.environment["FLACCY_SCROLL"].flatMap(Double.init), let screen else { return }
        for list in lists(under: screen.view) {
            list.layoutIfNeeded()
            let top = -list.adjustedContentInset.top
            let end = max(list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom, top)
            list.setContentOffset(CGPoint(x: 0, y: top + (end - top) * share), animated: false)
        }
    }

    /// The views that scroll up and down, none inside another.
    private static func lists(under view: UIView) -> [UIScrollView] {
        if let list = view as? UIScrollView, list.contentSize.height > list.bounds.height, list.bounds.height > 200 { return [list] }
        return view.subviews.flatMap(lists)
    }

    private static func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }
}
#endif
