import UIKit
import XCTest
@testable import flaccy

/// The navigation bar is dark over a dark page and nowhere else, however the dark page goes.
nonisolated final class DarkPageTests: XCTestCase {

    private final class DarkPage: UIViewController {
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            setNavigationBarDark(true)
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            setNavigationBarDark(false)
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

    @MainActor private func window(holding root: UIViewController) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = root
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }
}
