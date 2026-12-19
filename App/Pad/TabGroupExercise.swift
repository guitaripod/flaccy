#if DEBUG && os(iOS)
import MidgarCore
import UIKit

/// Drives the Library's tab group through the size-class change that crashed Flaccy on iPadOS 18
/// ("All view controllers in a navigation controller must be distinct"): opens the Albums pivot,
/// pushes a page onto its stack, turns the window compact and regular again, then picks another
/// pivot. Each step checks that the stack UIKit rebuilds for the group and its selected pivot holds
/// each controller once, as iPadOS 18 joins them without dropping repeats, that the pushed page
/// survives the size changes, and that a new pivot starts from the Library's root. Logs
/// `TAB GROUP EXERCISE PASSED` or `TAB GROUP EXERCISE FAILED` with what broke.
///
/// Launch with `--exercise-tab-group` (on a device `FLACCY_ARGS=--exercise-tab-group`). On an
/// iPhone add `FLACCY_PAD_TABS=1`, which gives it the iPad's tab set, so the drill runs on the
/// iOS 18 the iPads here no longer have.
@MainActor
enum TabGroupExercise {

    static let launchArgument = "--exercise-tab-group"

    static func runIfRequested(tabs: AppTabBarController) {
        guard DebugLaunch.arguments.contains(launchArgument) else { return }
        Task { await run(tabs: tabs) }
    }

    private static func run(tabs: AppTabBarController) async {
        try? await Task.sleep(for: .seconds(2))
        guard let sidebar = tabs.padSidebar, let albums = sidebar.pivotTab(for: .albums),
              let songs = sidebar.pivotTab(for: .songs)
        else {
            MidgarLog.error("TAB GROUP EXERCISE FAILED: no iPad tab set (an iPhone needs FLACCY_PAD_TABS=1)", category: .ui)
            return
        }
        var failures: [String] = []
        let navigation = tabs.libraryNavigation

        tabs.selectedTab = albums
        try? await Task.sleep(for: .seconds(1))
        let page = ExercisePage()
        navigation.pushViewController(page, animated: false)
        try? await Task.sleep(for: .seconds(1))
        check("page pushed on Albums", navigation.viewControllers == [tabs.library, page], tabs: tabs, into: &failures)

        for sizeClass in [UIUserInterfaceSizeClass.compact, .regular, .compact] {
            tabs.traitOverrides.horizontalSizeClass = sizeClass
            try? await Task.sleep(for: .seconds(1.5))
            check(
                "page kept through a \(sizeClass == .compact ? "compact" : "regular") window",
                navigation.viewControllers == [tabs.library, page], tabs: tabs, into: &failures)
        }
        tabs.traitOverrides.remove(UITraitHorizontalSizeClass.self)
        try? await Task.sleep(for: .seconds(1.5))
        check("page kept with the window's own size", navigation.viewControllers == [tabs.library, page], tabs: tabs, into: &failures)

        tabs.selectedTab = songs
        try? await Task.sleep(for: .seconds(1.5))
        check("Songs starts from the Library's root", navigation.viewControllers == [tabs.library], tabs: tabs, into: &failures)

        tabs.selectedTab = albums
        if failures.isEmpty {
            MidgarLog.info("TAB GROUP EXERCISE PASSED", category: .ui)
        } else {
            MidgarLog.error("TAB GROUP EXERCISE FAILED: \(failures.joined(separator: "; "))", category: .ui)
        }
    }

    /// Records a failure when the step's own expectation fails or when the stack iPadOS 18 would
    /// build for the group's selected hierarchy (each tab's displayed controllers, joined in order)
    /// repeats a controller, which is the exception this drill guards against.
    private static func check(_ name: String, _ holds: Bool, tabs: AppTabBarController, into failures: inout [String]) {
        let joined = joinedStack(tabs: tabs)
        let distinct = Set(joined.map(ObjectIdentifier.init)).count == joined.count
        let stack = tabs.libraryNavigation.viewControllers.map { String(describing: type(of: $0)) }
        MidgarLog.info("Tab group \(name): \(holds && distinct ? "ok" : "FAILED"), stack \(stack), joined \(joined.count)", category: .ui)
        if !holds { failures.append(name) }
        if !distinct { failures.append("\(name): a controller repeats in the joined stack") }
    }

    private static func joinedStack(tabs: AppTabBarController) -> [UIViewController] {
        guard let sidebar = tabs.padSidebar else { return [] }
        var hierarchy: [UITab] = [sidebar.libraryGroup]
        if let child = sidebar.libraryGroup.selectedChild { hierarchy.append(child) }
        return hierarchy.flatMap { sidebar.stackContribution(of: $0) ?? [] }
    }
}

/// The page the drill pushes in place of an album, so it needs no library.
private final class ExercisePage: UIViewController {

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Tab Group Exercise"
        view.backgroundColor = .systemBackground
    }
}
#endif
