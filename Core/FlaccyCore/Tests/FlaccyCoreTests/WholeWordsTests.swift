import XCTest
@testable import FlaccyCore

final class WholeWordsTests: XCTestCase {

    private func pieces(_ text: String) -> [String] {
        WholeWords.pieces(of: text).map(String.init)
    }

    func testWordsPartedBySpacesAreOnePieceEach() {
        XCTAssertEqual(pieces("Zu Voreinstellungen hinzufügen"), ["Zu", "Voreinstellungen", "hinzufügen"])
        XCTAssertEqual(pieces("  Shuffle "), ["Shuffle"])
    }

    func testPunctuationStaysWithItsWord() {
        XCTAssertEqual(pieces("„Deine Musik.“"), ["„Deine", "Musik.“"])
        XCTAssertEqual(pieces("autoeq.app"), ["autoeq.app"])
    }

    func testALineMayEndAfterAHyphen() {
        XCTAssertEqual(pieces("Midgar-Universum"), ["Midgar-", "Universum"])
    }

    func testScriptsWithoutSpacesArePartedIntoTheirWords() {
        XCTAssertEqual(pieces("シャッフル"), ["シャッフル"])
        XCTAssertTrue(pieces("ファイルを選択").contains("ファイル"))
        XCTAssertGreaterThan(pieces("เพิ่มไปยังพรีเซ็ต").count, 1)
        XCTAssertEqual(pieces("เพิ่มไปยังพรีเซ็ต").joined(), "เพิ่มไปยังพรีเซ็ต")
    }

    func testKoreanWordsStayWhole() {
        XCTAssertEqual(pieces("대기열에 추가"), ["대기열에", "추가"])
    }

    func testNothingIsLostAndNothingComesFromNothing() {
        XCTAssertEqual(pieces(""), [])
        XCTAssertEqual(pieces("   "), [])
        XCTAssertEqual(pieces("🎵 Musik"), ["🎵", "Musik"])
    }
}
