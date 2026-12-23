import XCTest
@testable import FlaccyCore

/// The same cases as `linux/shared/src/unread_folders.rs`.
final class UnreadFoldersTests: XCTestCase {

    private func unread(_ folders: String...) -> UnreadFolders {
        var unread = UnreadFolders()
        for folder in folders { unread.note(folder, cause: "no permission") }
        return unread
    }

    func testU1ASongIsHeldByAnyFolderAboveIt() {
        let unread = unread("Band", "Else/Disc 2")
        for held in ["Band/1.flac", "Band/Album/Disc 1/1.flac", "Else/Disc 2/1.flac"] {
            XCTAssertTrue(unread.hold(held), held)
        }
        for gone in ["Band.flac", "Bandwagon/1.flac", "Else/1.flac", "Else/Disc 1/1.flac", "Other/Band/1.flac", "1.flac"] {
            XCTAssertFalse(unread.hold(gone), gone)
        }
    }

    func testU2AMusicFolderThatCannotBeReadHoldsEverything() {
        XCTAssertTrue(unread("").hold("1.flac") && unread("").hold("Band/1.flac"))
        XCTAssertFalse(UnreadFolders().hold("1.flac"))
    }

    func testU3AMarkOnTheFirstLetterDoesNotHideTheFolder() {
        XCTAssertTrue(unread("Band").hold("Band/\u{308}1.flac"))
    }

    func testU4WhatIsSaidNamesAFolderTheCauseAndWhatStays() {
        XCTAssertNil(UnreadFolders().summary(kept: 3))
        XCTAssertEqual(unread("Band").summary(kept: 0), "Couldn't read Band: no permission.")
        XCTAssertEqual(unread("Band").summary(kept: 1), "Couldn't read Band: no permission. The song the library has in it stays.")
        XCTAssertEqual(
            unread("Band", "Else").summary(kept: 12),
            "Couldn't read Band and another folder: no permission. The 12 songs the library has in them stay."
        )
        XCTAssertEqual(unread("", "Band", "Else").summary(kept: 0), "Couldn't read the music folder and 2 other folders: no permission.")
    }
}
