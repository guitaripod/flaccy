import FlaccyCore
import XCTest

/// What goes to the watch and what comes back from it.
final class DiscoverWristTests: XCTestCase {

    private let week = (0..<3).map { Discover.Leaf(day: 20_811 + Int64($0), id: "Q\($0)", title: "Album \($0)", credit: "Artist \($0)", art: "Music/uuid-\($0)/a.jpg", because: "Someone") }
    private let trending = [Discover.Leaf(id: "Q1", title: "Album 1", credit: "Artist 1"), Discover.Leaf(id: "Q7", title: "Album 7", credit: "Artist 7")]

    private func wrist(_ places: [Discover.Place] = [.owned, .wanted, .part(3), .wanted, .none]) -> Discover.Wrist {
        Discover.Wrist(week: week, trending: trending, places: places)
    }

    func testTheSameContentIsTheSameBytesAndComesBackWhole() throws {
        let sent = try XCTUnwrap(wrist().encoded)
        XCTAssertEqual(sent, wrist().encoded)
        XCTAssertEqual(Discover.Wrist(encoded: sent), wrist())
        XCTAssertNotEqual(sent, wrist([.owned, .none, .none, .none, .none]).encoded)
        XCTAssertNil(Discover.Wrist(encoded: Data("{}".utf8)))
        XCTAssertNil(Discover.Wrist(encoded: nil))
    }

    func testAnAlbumStandsWhereThePhoneSaysAndAPartOfOneCountsAsNone() {
        XCTAssertEqual(["Q0", "Q1", "Q2", "Q7", "Q9"].map(wrist().place), [.owned, .wanted, .none, .none, .none])
    }

    func testAnAlbumOwnedElsewhereSaysSoAndIsNotWished() throws {
        let held = wrist([.held, .wanted, .none, .none, .none])
        XCTAssertEqual(held.place(of: "Q0"), .held)
        XCTAssertEqual(Discover.Wrist(encoded: held.encoded), held)
        XCTAssertFalse(String(decoding: try XCTUnwrap(wrist().encoded), as: UTF8.self).contains("held"), "a watch from before reads the rest the same")
        var kept = Discover.Wrists(wrist([.none, .none, .none, .none, .none]))
        kept.wish(Discover.Wish(album: week[0], isWanted: true))
        kept.take(held)
        XCTAssertEqual(kept.place(of: "Q0"), .held)
        XCTAssertTrue(kept.unheard.isEmpty)
    }

    func testTheAlbumOfTheDayTurnsAtFiveInTheMorningAndEndsWithTheWeek() throws {
        let morning = Date(timeIntervalSince1970: 20_811 * 86_400 + 5 * 3_600)
        XCTAssertEqual(wrist().today(at: morning, secondsFromGMT: 0)?.id, "Q0")
        XCTAssertNil(wrist().today(at: morning.addingTimeInterval(-1), secondsFromGMT: 0))
        XCTAssertEqual(wrist().today(at: morning.addingTimeInterval(86_400), secondsFromGMT: 0)?.id, "Q1")
        XCTAssertEqual(wrist().today(at: morning.addingTimeInterval(-7_200), secondsFromGMT: 7_200)?.id, "Q0")
        XCTAssertNil(wrist().today(at: morning.addingTimeInterval(3 * 86_400), secondsFromGMT: 0))
    }

    func testAWishStandsUntilThePhoneSaysTheSame() throws {
        var kept = Discover.Wrists(wrist())
        kept.wish(Discover.Wish(album: trending[1], isWanted: true))
        kept.wish(Discover.Wish(album: week[1], isWanted: false))
        XCTAssertEqual(["Q7", "Q1"].map(kept.place), [.wanted, .none])
        XCTAssertEqual(kept.unheard, [Discover.Wish(album: week[1], isWanted: false), Discover.Wish(album: trending[1], isWanted: true)])

        kept.take(wrist())
        XCTAssertEqual(["Q7", "Q1"].map(kept.place), [.wanted, .none], "sent before the wishes came")
        kept.take(wrist([.owned, .none, .none, .none, .wanted]))
        XCTAssertEqual(["Q7", "Q1"].map(kept.place), [.wanted, .none])
        XCTAssertTrue(kept.unheard.isEmpty)
        kept.take(wrist())
        XCTAssertEqual(["Q7", "Q1"].map(kept.place), [.none, .wanted], "changed on the phone later")
    }

    func testAWishForAnAlbumThatIsOwnedOrGoneIsForgotten() {
        var kept = Discover.Wrists(wrist([.none, .none, .none, .none, .none]))
        kept.wish(Discover.Wish(album: week[0], isWanted: true))
        kept.take(wrist())
        XCTAssertEqual(kept.place(of: "Q0"), .owned)
        XCTAssertTrue(kept.unheard.isEmpty)
        kept.wish(Discover.Wish(album: week[2], isWanted: true))
        kept.take(Discover.Wrist(week: [], trending: trending, places: [.none, .none]))
        XCTAssertTrue(kept.unheard.isEmpty)
    }

    func testAWishComesBackWhole() {
        let wish = Discover.Wish(album: week[0], isWanted: true)
        XCTAssertEqual(Discover.Wish(encoded: wish.encoded), wish)
        XCTAssertNil(Discover.Wish(encoded: Data()))
    }
}
