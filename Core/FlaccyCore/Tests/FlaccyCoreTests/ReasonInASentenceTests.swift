import FlaccyCore
import XCTest

final class ReasonInASentenceTests: XCTestCase {

    func testAWholeSentenceGivesUpItsFullStop() {
        XCTAssertEqual("There isn\u{2019}t enough space.".withoutFullStop, "There isn\u{2019}t enough space")
        XCTAssertEqual("空き容量が不足しています。".withoutFullStop, "空き容量が不足しています")
        XCTAssertEqual("The disk is full.\n".withoutFullStop, "The disk is full")
    }

    func testAnythingElseStaysAsItIs() {
        XCTAssertEqual("the file is read-only".withoutFullStop, "the file is read-only")
        XCTAssertEqual("Still waiting...".withoutFullStop, "Still waiting...")
        XCTAssertEqual("Still waiting\u{2026}".withoutFullStop, "Still waiting\u{2026}")
        XCTAssertEqual("Why?".withoutFullStop, "Why?")
        XCTAssertEqual("".withoutFullStop, "")
    }
}
