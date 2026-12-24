import Foundation
import GRDB
import XCTest
@testable import FlaccyEngine

final class LibraryObstacleTests: XCTestCase {

    private let plenty: Int64 = 1 << 34

    func testAFullDeviceIsNamedByTheAnswerItGives() {
        XCTAssertEqual(LibraryObstacle(DatabaseError(resultCode: .SQLITE_FULL), freeSpace: plenty), .noSpace)
        XCTAssertEqual(LibraryObstacle(DatabaseError(resultCode: .SQLITE_FULL), freeSpace: nil), .noSpace)
        XCTAssertEqual(LibraryObstacle(CocoaError(.fileWriteOutOfSpace), freeSpace: plenty), .noSpace)
    }

    func testAFullDeviceIsNamedByTheSpaceLeftWhenSQLiteSaysSomethingElse() {
        XCTAssertEqual(LibraryObstacle(DatabaseError(resultCode: .SQLITE_CANTOPEN), freeSpace: 4096), .noSpace)
        XCTAssertEqual(LibraryObstacle(DatabaseError(resultCode: .SQLITE_IOERR), freeSpace: 0), .noSpace)
        XCTAssertEqual(LibraryObstacle(DatabaseError(resultCode: .SQLITE_CANTOPEN), isHeldBack: true, freeSpace: 0), .other("SQLite 14"))
    }

    func testAFileTheSystemKeepsIsHeldBackAndOneThatIsNotThereIsNot() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("held-back-\(UUID().uuidString).sqlite")
        XCTAssertFalse(DatabaseManager.isHeldBack(fileAt: file.path))
        try Data("library".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertFalse(DatabaseManager.isHeldBack(fileAt: file.path))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        XCTAssertTrue(DatabaseManager.isHeldBack(fileAt: file.path))
    }

    func testAnythingElseIsNamedByItsCodeOrItsWords() {
        XCTAssertEqual(LibraryObstacle(DatabaseError(resultCode: .SQLITE_CANTOPEN), freeSpace: plenty), .other("SQLite 14"))
        XCTAssertEqual(LibraryObstacle(DatabaseError(resultCode: .SQLITE_IOERR_READ), freeSpace: nil), .other("SQLite 266"))
        let denied = NSError(domain: "Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "The folder can\u{2019}t be read."])
        XCTAssertEqual(LibraryObstacle(denied, freeSpace: plenty), .other("The folder can\u{2019}t be read"))
    }
}
