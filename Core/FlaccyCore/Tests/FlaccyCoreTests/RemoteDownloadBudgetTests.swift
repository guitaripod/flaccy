import XCTest
@testable import FlaccyCore

final class RemoteDownloadBudgetTests: XCTestCase {
    private let gb: Int64 = 1_073_741_824

    func testADownloadThatFitsIsAllowed() {
        XCTAssertEqual(
            RemoteDownloadBudget.verdict(adding: 2 * gb, downloaded: 3 * gb, free: 100 * gb),
            .fits)
    }

    func testTheDevicesAllowanceOfDownloadsIsTheFirstRefusal() {
        XCTAssertEqual(
            RemoteDownloadBudget.verdict(adding: 2 * gb, downloaded: 24 * gb, free: 500 * gb),
            .overCap(excess: gb))
    }

    func testADownloadThatWouldLeaveNoRoomForAnythingElseIsRefused() {
        XCTAssertEqual(
            RemoteDownloadBudget.verdict(adding: 10 * gb, downloaded: 0, free: 12 * gb),
            .underFloor(shortfall: 3 * gb))
    }

    func testTheFloorIsWhatIsLeftAfterTheDownload() {
        XCTAssertEqual(
            RemoteDownloadBudget.verdict(adding: 4 * gb, downloaded: 0, free: 9 * gb),
            .fits)
        XCTAssertEqual(
            RemoteDownloadBudget.verdict(adding: 5 * gb, downloaded: 0, free: 9 * gb),
            .underFloor(shortfall: gb))
    }

    func testASongOfUnknownSizeIsJudgedByWhatIsAlreadyHeld() {
        XCTAssertEqual(
            RemoteDownloadBudget.verdict(adding: 0, downloaded: 25 * gb, free: 100 * gb),
            .fits)
        XCTAssertEqual(
            RemoteDownloadBudget.verdict(adding: 0, downloaded: 26 * gb, free: 100 * gb),
            .overCap(excess: gb))
    }

    func testAnAllowanceAndAFloorCanBeSetForADevice() {
        XCTAssertEqual(
            RemoteDownloadBudget.verdict(
                adding: gb, downloaded: 10 * gb, free: 100 * gb, capBytes: 10 * gb),
            .overCap(excess: gb))
        XCTAssertEqual(
            RemoteDownloadBudget.verdict(
                adding: gb, downloaded: 0, free: 10 * gb, floorBytes: 10 * gb),
            .underFloor(shortfall: gb))
    }
}
