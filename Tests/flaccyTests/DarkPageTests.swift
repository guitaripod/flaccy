import UIKit
import XCTest
@testable import flaccy

/// The bars are dark around a dark page and nowhere else, however the dark page goes.
nonisolated final class DarkPageTests: XCTestCase {

    private final class DarkPage: UIViewController {
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            setBarsDark(true)
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            setBarsDark(false)
        }
    }

    @MainActor func testTheBarIsDarkOnlyOverADarkPage() throws {
        let navigation = UINavigationController(rootViewController: UIViewController())
        let window = try window(holding: navigation)
        defer { window.isHidden = true }
        XCTAssertEqual(navigation.navigationBar.overrideUserInterfaceStyle, .unspecified)

        navigation.pushViewController(DarkPage(), animated: false)
        window.layoutIfNeeded()
        XCTAssertEqual(navigation.navigationBar.overrideUserInterfaceStyle, .dark)

        navigation.pushViewController(DarkPage(), animated: false)
        window.layoutIfNeeded()
        XCTAssertEqual(navigation.navigationBar.overrideUserInterfaceStyle, .dark)

        navigation.pushViewController(UIViewController(), animated: false)
        window.layoutIfNeeded()
        XCTAssertEqual(navigation.navigationBar.overrideUserInterfaceStyle, .unspecified)

        navigation.popViewController(animated: false)
        window.layoutIfNeeded()
        XCTAssertEqual(navigation.navigationBar.overrideUserInterfaceStyle, .dark)
    }

    @MainActor func testAPageSentAwayAtOnceGivesTheBarItsLookBack() throws {
        let navigation = UINavigationController(rootViewController: UIViewController())
        let window = try window(holding: navigation)
        defer { window.isHidden = true }
        navigation.pushViewController(DarkPage(), animated: false)
        window.layoutIfNeeded()

        navigation.popToRootViewController(animated: false)
        window.layoutIfNeeded()
        XCTAssertEqual(navigation.navigationBar.overrideUserInterfaceStyle, .unspecified)

        navigation.pushViewController(DarkPage(), animated: false)
        window.layoutIfNeeded()
        navigation.popToRootViewController(animated: false)
        navigation.pushViewController(UIViewController(), animated: false)
        window.layoutIfNeeded()
        XCTAssertEqual(navigation.navigationBar.overrideUserInterfaceStyle, .unspecified)

        navigation.pushViewController(DarkPage(), animated: false)
        window.layoutIfNeeded()
        navigation.popToRootViewController(animated: false)
        navigation.pushViewController(DarkPage(), animated: false)
        window.layoutIfNeeded()
        XCTAssertEqual(navigation.navigationBar.overrideUserInterfaceStyle, .dark)
    }

    @MainActor func testTheTabBarIsDarkUnderADarkPageOnly() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("Before iOS 26 the tab bar has a background of its own") }
        let tabs = AppTabBarController()
        let window = try window(holding: tabs)
        defer { window.isHidden = true }
        let navigation = try XCTUnwrap(tabs.selectedViewController as? UINavigationController)
        let home = try XCTUnwrap(navigation.topViewController)
        XCTAssertFalse(isHeldDark(tabs.tabBar, within: tabs.view))

        navigation.pushViewController(DarkPage(), animated: false)
        window.layoutIfNeeded()
        XCTAssertTrue(isHeldDark(tabs.tabBar, within: tabs.view))
        XCTAssertFalse(isHeldDark(navigation.view, within: tabs.view), "Only the bars change, not the page or its neighbours")

        navigation.popToRootViewController(animated: false)
        window.layoutIfNeeded()
        XCTAssertFalse(isHeldDark(tabs.tabBar, within: tabs.view))
        XCTAssertFalse(isHeldDark(home.view, within: tabs.view))
    }

    @MainActor func testTheTabBarStaysDarkBetweenTwoDarkPagesInAnyOrder() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("Before iOS 26 the tab bar has a background of its own") }
        let tabs = AppTabBarController()
        let window = try window(holding: tabs)
        defer { window.isHidden = true }
        let pages = [UIViewController(), UIViewController()]
        let stacks = pages.map(UINavigationController.init(rootViewController:))
        defer { withExtendedLifetime(stacks) {} }
        tabs.keepBarsDark(true, for: pages[0])
        tabs.keepBarsDark(true, for: pages[1])
        tabs.keepBarsDark(false, for: pages[0])
        XCTAssertTrue(isHeldDark(tabs.tabBar, within: tabs.view))
        tabs.keepBarsDark(false, for: pages[1])
        XCTAssertFalse(isHeldDark(tabs.tabBar, within: tabs.view))
    }

    @MainActor func testThePlaceChosenInTheSidebarIsNotLeftDarkByThePageThatStoodThere() throws {
        let tabs = AppTabBarController()
        let window = try window(holding: tabs)
        defer { window.isHidden = true }
        try openADarkPage(in: tabs, window: window)
        tabs.show(.home)
        settle(window)
        try assertTheLibraryIsLight(in: tabs, "Another place was chosen")

        tabs.showLibrary(.songs)
        settle(window)
        try assertTheLibraryIsLight(in: tabs, "The Library was opened at its top again")
    }

    @MainActor func testAPagePoppedAsItsTabGoesLeavesNothingDarkForTheWayBack() throws {
        let tabs = AppTabBarController()
        let window = try window(holding: tabs)
        defer { window.isHidden = true }
        try openADarkPage(in: tabs, window: window)
        tabs.libraryNavigation.popToRootViewController(animated: false)
        tabs.show(.search)
        settle(window)
        tabs.show(.library)
        settle(window)
        try assertTheLibraryIsLight(in: tabs, "Popped, then left")

        try openADarkPage(in: tabs, window: window)
        tabs.show(.search)
        tabs.libraryNavigation.popToRootViewController(animated: false)
        settle(window)
        tabs.show(.library)
        settle(window)
        try assertTheLibraryIsLight(in: tabs, "Left, then popped")
    }

    @MainActor func testADarkPageInThePlaceOfAnotherKeepsTheBarsDark() throws {
        let tabs = AppTabBarController()
        let window = try window(holding: tabs)
        defer { window.isHidden = true }
        try openADarkPage(in: tabs, window: window)
        tabs.show(.home)
        settle(window)
        tabs.show(.library)
        tabs.libraryNavigation.popToRootViewController(animated: false)
        tabs.libraryNavigation.pushViewController(DarkPage(), animated: false)
        settle(window)
        XCTAssertEqual(tabs.libraryNavigation.navigationBar.overrideUserInterfaceStyle, .dark)
        if #available(iOS 26.0, *) { XCTAssertTrue(isHeldDark(tabs.tabBar, within: tabs.view)) }
    }

    @MainActor private func openADarkPage(in tabs: AppTabBarController, window: UIWindow) throws {
        tabs.show(.library)
        tabs.libraryNavigation.popToRootViewController(animated: false)
        settle(window)
        tabs.libraryNavigation.pushViewController(DarkPage(), animated: false)
        settle(window)
        XCTAssertEqual(tabs.libraryNavigation.navigationBar.overrideUserInterfaceStyle, .dark)
    }

    @MainActor private func assertTheLibraryIsLight(in tabs: AppTabBarController, _ moment: String) throws {
        XCTAssertEqual(tabs.libraryNavigation.navigationBar.overrideUserInterfaceStyle, .unspecified, moment)
        if #available(iOS 26.0, *) { XCTAssertFalse(isHeldDark(tabs.tabBar, within: tabs.view), moment) }
    }

    @MainActor private func settle(_ window: UIWindow) {
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
    }

    @MainActor func testTheBarsAreAllThatLiesBesideThePagesButTheSidebar() {
        let size = CGSize(width: 800, height: 1000)
        let root = UIView(frame: CGRect(origin: .zero, size: size))
        let pages = UIView(frame: root.bounds)
        let page = UIView(frame: root.bounds)
        let container = UIView(frame: root.bounds)
        let topBar = UIView(frame: CGRect(x: 0, y: 30, width: 800, height: 44))
        let sidebar = UIView(frame: CGRect(x: 0, y: 0, width: 280, height: 1000))
        let bottomBars = UIView(frame: CGRect(x: 0, y: 930, width: 800, height: 70))
        [pages, container].forEach(root.addSubview)
        [topBar, sidebar, bottomBars].forEach(container.addSubview)

        XCTAssertEqual(AppTabBarController.bars(in: root, around: [page], sparingSidebar: true), [], "No page is in it yet")
        pages.addSubview(page)
        XCTAssertEqual(AppTabBarController.bars(in: root, around: [page], sparingSidebar: false), [container])
        XCTAssertEqual(AppTabBarController.bars(in: root, around: [page], sparingSidebar: true), [topBar, bottomBars])
    }

    @MainActor private func isHeldDark(_ view: UIView, within root: UIView) -> Bool {
        sequence(first: view, next: \.superview).prefix { $0 !== root }.contains { $0.overrideUserInterfaceStyle == .dark }
    }

    @MainActor private func window(holding root: UIViewController) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = root
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }
}
