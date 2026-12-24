import XCTest
@testable import FlaccyCore

/// Mirrored in `linux/library/src/cover_search.rs`.
final class CoverSearchTests: XCTestCase {

    func testACatalogIsAskedForTheAlbumAndNotItsEdition() {
        let cases = [
            ("The Dark Side Of The Moon [2011 Remastered Version]", "The Dark Side Of The Moon"),
            ("Rumours (Super Deluxe Edition)", "Rumours"),
            ("Random Access Memories (10th Anniversary Edition) [CD1]", "Random Access Memories"),
            ("Abbey Road (Super Deluxe Edition) [2019 Remix & Remaster]", "Abbey Road"),
            ("Nevermind - Remastered", "Nevermind"),
            ("Legend: Deluxe Edition", "Legend"),
            ("Score (Disc 2)", "Score"),
            ("In Rainbows", "In Rainbows"),
        ]
        for (written, asked) in cases { XCTAssertEqual(CoverSearch.catalogTitle(written), asked) }
    }

    func testARecordWithACoverOfItsOwnKeepsItsName() {
        for title in [
            "1989 (Taylor's Version)", "Weezer (Blue Album)", "MTV Unplugged (Live)", "Greatest Hits, Vol. 2",
            "Mario: Super Hits", "÷", "Unfinished (Deluxe", "Bangarang - EP",
        ] { XCTAssertEqual(CoverSearch.catalogTitle(title), title) }
        XCTAssertEqual(CoverSearch.catalogTitle("1989 (Taylor's Version) [Deluxe]"), "1989 (Taylor's Version)")
        XCTAssertEqual(CoverSearch.catalogTitle("÷ (Deluxe)"), "÷")
        XCTAssertEqual(CoverSearch.catalogTitle("(Deluxe Edition)"), "(Deluxe Edition)")
    }

    private func answer(_ catalog: Int, _ place: Int, _ score: Double, title: String = "Album", artist: String = "Artist") -> CoverSearch.Answer {
        CoverSearch.Answer(catalog: catalog, place: place, title: title, artist: artist, score: score)
    }

    func testTheClosestAnswersLeadAndWeakOnesGoOnceThereAreEnough() {
        let strong = [answer(1, 0, 0.7), answer(0, 1, 1), answer(0, 0, 1)]
        let weak = [answer(2, 0, 0.3)]
        XCTAssertEqual(CoverSearch.shown(strong + weak, words: nil, everyCatalogAnswered: true), [2, 1, 0])
        XCTAssertEqual(CoverSearch.shown(Array(strong.prefix(2)) + weak, words: nil, everyCatalogAnswered: true), [1, 0, 2])
    }

    func testAWeakAnswerWaitsForTheLastCatalog() {
        let answers = [answer(0, 0, 0.3), answer(0, 1, 1)]
        XCTAssertEqual(CoverSearch.shown(answers, words: nil, everyCatalogAnswered: false), [1])
        XCTAssertEqual(CoverSearch.shown(answers, words: nil, everyCatalogAnswered: true), [1, 0])
    }

    func testAnAnswerThatSharesNothingIsNeverShown() {
        let answers = [answer(0, 0, 0), answer(1, 0, 0.15), answer(1, 1, 0.3)]
        XCTAssertEqual(CoverSearch.shown(answers, words: nil, everyCatalogAnswered: true), [2])
    }

    func testCoversOnTheShelfKeepTheirPlacesWhenACatalogAnswersLate() {
        XCTAssertEqual(CoverSearch.keeping(["b", "d"], before: ["a", "b", "c"]), ["b", "d", "a", "c"])
        XCTAssertEqual(CoverSearch.keeping([], before: ["a", "b"]), ["a", "b"])
    }

    func testTypedWordsLetTheCatalogsTakeTurns() {
        let apple = (0..<30).map { answer(0, $0, 0, title: "Kid A \($0)", artist: "Radiohead") }
        let deezer = [answer(1, 0, 0, title: "Kid A", artist: "Radiohead"), answer(1, 1, 1, title: "Pablo Honey", artist: "Radiohead")]
        let shown = CoverSearch.shown(apple + deezer, words: "radiohead kid a", everyCatalogAnswered: false)
        XCTAssertEqual(shown.count, CoverSearch.resultCap)
        XCTAssertEqual(Array(shown.prefix(3)), [0, 30, 1])
        XCTAssertFalse(shown.contains(31), "an answer without every word comes after all that hold them")
    }

    private func picture(_ seed: Int, brightness: Int = 0) -> CoverFingerprint {
        let count = CoverFingerprint.side * CoverFingerprint.side
        return CoverFingerprint(rgb: (0..<count).flatMap { at in
            [UInt8](repeating: UInt8((at * seed) % 97 + 60 + brightness), count: 3)
        })!
    }

    private func plain(_ red: UInt8, _ green: UInt8, _ blue: UInt8) -> CoverFingerprint {
        let count = CoverFingerprint.side * CoverFingerprint.side
        return CoverFingerprint(rgb: (0..<count).flatMap { _ in [red, green, blue] })!
    }

    /// A plain grey ground where every seventh place is darker by `depth`.
    private func speckled(_ ground: UInt8, by depth: UInt8) -> CoverFingerprint {
        let count = CoverFingerprint.side * CoverFingerprint.side
        return CoverFingerprint(rgb: (0..<count).flatMap { at in
            [UInt8](repeating: at.isMultiple(of: 7) ? ground - depth : ground, count: 3)
        })!
    }

    func testOnePictureIsKnownAgainAndTwoAreNot() {
        XCTAssertTrue(picture(31).isSamePicture(as: picture(31, brightness: 5)))
        XCTAssertFalse(picture(31).isSamePicture(as: picture(43)))
        XCTAssertFalse(plain(255, 255, 255).isSamePicture(as: plain(0, 0, 0)), "a white album is not a black one")
        XCTAssertTrue(plain(250, 250, 250).isSamePicture(as: speckled(250, by: 6)), "noise on a plain ground is no other picture")
        XCTAssertFalse(plain(250, 250, 250).isSamePicture(as: speckled(250, by: 40)), "a mark on a plain ground is")
        XCTAssertNil(CoverFingerprint(rgb: [1, 2, 3]))
    }

    func testTheShelfHoldsEachPictureOnceAndOnlyThoseThatArrived() {
        let pictures = ["a": picture(31), "b": picture(31), "c": picture(43)]
        XCTAssertEqual(CoverSearch.shelf(ranked: ["a", "b", "missing", "c"], pictures: pictures, chosen: nil), ["a", "c"])
        XCTAssertEqual(CoverSearch.shelf(ranked: ["a", "b", "c"], pictures: pictures, chosen: "b"), ["b", "c"])
    }
}
