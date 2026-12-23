import XCTest
@testable import FlaccyCore

/// Mirrored by the tests in `linux/shared/src/lyrics/korean_words.rs`.
final class KoreanWordsTests: XCTestCase {

    private func words(_ text: String) -> [String] {
        let units = Array(text.utf16)
        return KoreanWords.ranges(in: text).map { String(decoding: units[$0], as: UTF16.self) }
    }

    func testEveryWordOfMoreThanOneSyllableIsFound() {
        XCTAssertEqual(words("나는 오늘도 너를 기다려"), ["나는", "오늘도", "너를", "기다려"])
        XCTAssertEqual(words("그 밤 별"), [])
    }

    func testWordsMixedWithLatinLettersAndDigitsStayWhole() {
        XCTAssertEqual(words("Love를 2024년에 봤어"), ["Love를", "2024년에", "봤어"])
    }

    func testPunctuationEndsAWord() {
        XCTAssertEqual(words("(사랑해, 너를!)"), ["사랑해", "너를"])
        XCTAssertEqual(words("봄-여름"), ["여름"])
    }

    func testChineseAndJapaneseAreLeftToTheTextEngine() {
        XCTAssertEqual(words("夜空中最亮的星"), [])
        XCTAssertEqual(words("雨が降る夜に"), [])
        XCTAssertEqual(words("사랑愛하는"), ["사랑", "하는"])
    }

    func testOtherScriptsHaveNoneAndCountsAreInUTF16() {
        XCTAssertEqual(words("Only passing through"), [])
        XCTAssertEqual(KoreanWords.ranges(in: "🎵 노래 끝"), [3..<5])
        XCTAssertEqual(KoreanWords.ranges(in: ""), [])
    }
}
