import XCTest
@testable import FlaccyCore

/// Mirrored in `linux/shared/src/reading_pace.rs`.
final class ReadingPaceTests: XCTestCase {

    func testAShortWordStaysLongEnoughToNotice() {
        XCTAssertEqual(ReadingPace.seconds(for: ""), 2.5)
        XCTAssertEqual(ReadingPace.seconds(for: "Added to queue"), 2.5)
    }

    func testASentenceStaysAsLongAsItTakesToRead() {
        XCTAssertEqual(ReadingPace.seconds(for: String(repeating: "a", count: 90)), 6)
    }

    func testAParagraphDoesNotStayForever() {
        XCTAssertEqual(ReadingPace.seconds(for: String(repeating: "a", count: 900)), 10)
    }

    func testChineseJapaneseAndKoreanCountForTwoLettersEach() {
        XCTAssertEqual(ReadingPace.seconds(for: String(repeating: "曲", count: 45)), 6)
        XCTAssertEqual(ReadingPace.seconds(for: String(repeating: "あ", count: 45)), 6)
        XCTAssertEqual(ReadingPace.seconds(for: String(repeating: "곡", count: 45)), 6)
    }
}
