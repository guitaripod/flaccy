import XCTest
@testable import flaccy

/// What Get Info says when files could not take the new details, in whatever language the tests run.
nonisolated final class TrackInfoCopyTests: XCTestCase {

    @MainActor
    func testAFileThatTookNoTagsIsNamedWithTheReason() {
        let failures = [failure("01 One.flac", "damaged"), failure("02 Two.flac", "unreadable")]
        for message in [TrackInfoCopy.saveTagFailures(failures), TrackInfoCopy.revertTagFailures(failures)] {
            XCTAssertTrue(message.contains("01 One.flac, 02 Two.flac"), message)
            XCTAssertTrue(message.contains("damaged; unreadable"), message)
            XCTAssertFalse(message.contains("\u{2026}"), message)
        }
    }

    @MainActor
    func testAnAlbumOnADriveThatTakesNoWritingNamesItsFirstFilesAndTheReasonOnce() {
        let failures = (1...20).map { failure("\($0).flac", "read-only") }
        for message in [TrackInfoCopy.saveTagFailures(failures), TrackInfoCopy.revertTagFailures(failures)] {
            XCTAssertTrue(message.contains("1.flac, 2.flac, \u{2026}"), message)
            XCTAssertFalse(message.contains("3.flac"), message)
            XCTAssertEqual(message.components(separatedBy: "read-only").count, 2, message)
        }
    }

    private func failure(_ name: String, _ reason: String) -> TrackInfoService.TagWriteFailure {
        TrackInfoService.TagWriteFailure(name: name, reason: reason)
    }
}
