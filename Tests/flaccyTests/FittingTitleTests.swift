import UIKit
import XCTest
@testable import flaccy

nonisolated final class FittingTitleTests: XCTestCase {

    /// A bar that is handed a bare label for its title turns the label's shrinking off, so a title a little too long for the
    /// room between the buttons ended in an ellipsis.
    @MainActor
    func testATitleIsDrawnSmallerWhereTheButtonsLeaveItTooLittleRoom() throws {
        let page = UIViewController()
        page.navigationItem.setFittingTitle("Titellautstärken")
        page.navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Alle zurücksetzen", primaryAction: UIAction { _ in })
        show(page, width: 375)
        let label = try XCTUnwrap((page.navigationItem.titleView as? FittingTitleView)?.label)
        XCTAssertTrue(label.adjustsFontSizeToFitWidth)
        XCTAssertLessThan(label.bounds.width, label.intrinsicContentSize.width, "the title fits as it is, so this proves nothing")
        XCTAssertGreaterThanOrEqual(label.bounds.width, label.intrinsicContentSize.width * label.minimumScaleFactor)
    }

    /// The width a title takes follows its text: a playlist's bar counts the chosen songs, from "Select" on.
    @MainActor
    func testANewTitleGetsTheRoomItNeeds() throws {
        let page = UIViewController()
        page.navigationItem.setFittingTitle("Select")
        show(page, width: 375)
        page.navigationItem.setFittingTitle("127 Selected")
        page.view.window?.layoutIfNeeded()
        let label = try XCTUnwrap((page.navigationItem.titleView as? FittingTitleView)?.label)
        XCTAssertEqual(label.bounds.width, label.intrinsicContentSize.width, accuracy: 1)
        XCTAssertEqual(page.navigationItem.title, "127 Selected")
    }

    @MainActor
    func testTheBarNamesThePageOnceItsOwnNameHasGoneUnderTheBar() {
        let page = UIViewController()
        let list = UIScrollView(frame: CGRect(x: 0, y: 0, width: 375, height: 667))
        let heading = UILabel(frame: CGRect(x: 20, y: 100, width: 200, height: 40))
        list.contentInsetAdjustmentBehavior = .never
        list.contentSize = CGSize(width: 375, height: 3000)
        list.addSubview(heading)
        page.view.addSubview(list)
        XCTAssertEqual(page.titleVisibility(behind: heading, in: list), 0, "before the page is on screen")
        show(page, width: 375)
        let bar = page.view.safeAreaInsets.top
        XCTAssertEqual(page.titleVisibility(behind: heading, in: list), 0)
        list.contentOffset.y = 140 - bar
        XCTAssertEqual(page.titleVisibility(behind: heading, in: list), 0)
        list.contentOffset.y = 150 - bar
        XCTAssertEqual(page.titleVisibility(behind: heading, in: list), 0.5, accuracy: 0.05)
        list.contentOffset.y = 400
        XCTAssertEqual(page.titleVisibility(behind: heading, in: list), 1)
        XCTAssertEqual(page.titleVisibility(behind: nil, in: list), 1, "a heading whose row the list has let go of is out of sight")
    }

    @MainActor
    private func show(_ page: UIViewController, width: CGFloat) {
        let navigation = UINavigationController(rootViewController: UIViewController())
        navigation.pushViewController(page, animated: false)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 667))
        window.rootViewController = navigation
        window.isHidden = false
        window.layoutIfNeeded()
        addTeardownBlock { @MainActor in window.isHidden = true }
    }
}
