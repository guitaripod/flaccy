import Testing
import UIKit

@testable import Flaccy

@MainActor
struct TVTabControllerTests {

    /// tvOS 18 drops every tab after the seventh, and the last one is the way to Settings.
    @Test func everyPlaceFitsInTheBarOfTvOS18() throws {
        let tabs = TVTabController()
        tabs.loadViewIfNeeded()
        let places = try #require(tabs.viewControllers)
        #expect(places.count <= 7)
        #expect(places.last is TVSettingsViewController)
    }

    @Test func aNoticeLeadsToSettings() {
        let tabs = TVTabController()
        tabs.loadViewIfNeeded()
        tabs.showSettings()
        #expect(tabs.selectedViewController is TVSettingsViewController)
    }
}
