import XCTest
@testable import FlaccyCore

/// Grokipedia page links built from English Wikipedia titles. Each test has a twin of the same name in
/// `linux/shared/src/artist/lookup.rs`.
final class GrokipediaTests: XCTestCase {

    func testGrokipediaPageFromTheEnglishTitle() {
        XCTAssertEqual(Grokipedia.pageURL(title: "Nirvana (band)")?.absoluteString, "https://grokipedia.com/page/Nirvana_(band)")
        XCTAssertEqual(Grokipedia.pageURL(title: "Guns N' Roses")?.absoluteString, "https://grokipedia.com/page/Guns_N'_Roses")
        XCTAssertEqual(Grokipedia.pageURL(title: "Björk")?.absoluteString, "https://grokipedia.com/page/Bj%C3%B6rk")
    }

    func testGrokipediaPageKeepsOneSegment() {
        XCTAssertEqual(Grokipedia.pageURL(title: "AC/DC")?.absoluteString, "https://grokipedia.com/page/AC%2FDC")
        XCTAssertEqual(Grokipedia.pageURL(title: "Florence + the Machine")?.absoluteString, "https://grokipedia.com/page/Florence_%2B_the_Machine")
        XCTAssertNil(Grokipedia.pageURL(title: "  "))
    }

    func testATitleIsAlsoLookedForInSmallLetters() {
        XCTAssertEqual(Grokipedia.pageURLs(title: "Spider-Man: No Way Home").map(\.absoluteString), [
            "https://grokipedia.com/page/Spider-Man:_No_Way_Home", "https://grokipedia.com/page/spider_man:_no_way_home",
        ])
        XCTAssertEqual(Grokipedia.pageURLs(title: "1989").count, 1)
        XCTAssertEqual(Grokipedia.pageURLs(title: " "), [])
    }
}
