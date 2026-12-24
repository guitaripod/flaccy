import UIKit
import XCTest
@testable import flaccy

/// The cards at the top of Settings stand on the page, not on a row's slab.
nonisolated final class SettingsCardsTests: XCTestCase {

    @MainActor func testTheCardsKeepTheirClearGroundWhenThePageShowsThem() throws {
        let settings = SettingsViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UINavigationController(rootViewController: settings)
        window.isHidden = false
        window.layoutIfNeeded()
        let table = try XCTUnwrap(settings.tableView)
        let cell = try XCTUnwrap(table.visibleCells.compactMap { $0 as? MidgarEntryCell }.first)
        settings.tableView(table, willDisplay: cell, forRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(cell.backgroundColor, .clear)
    }
}
