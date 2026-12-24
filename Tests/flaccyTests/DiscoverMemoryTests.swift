import FlaccyCore
import XCTest
@testable import flaccy

/// The same three cases as `linux/library/src/discover/memory.rs`.
nonisolated final class DiscoverMemoryTests: XCTestCase {

    private var suite = ""

    override func setUp() {
        suite = "DiscoverMemoryTests-\(UUID().uuidString)"
    }

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    @MainActor
    private func memory() throws -> DiscoverMemory {
        DiscoverMemory(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
    }

    private func leaf(_ day: Int64, _ album: String) -> Discover.Leaf {
        Discover.Leaf(day: day, id: album)
    }

    @MainActor
    func testAPickStaysForItsDayAndMayReturnAfterNinety() throws {
        let first = try memory()
        for (day, album) in [(Int64(100), "a"), (150, "b"), (189, "c")] { first.lay([leaf(day, album)]) }
        XCTAssertEqual(first.past(before: 190), ["a", "b", "c"])
        XCTAssertEqual(first.past(before: 191), ["b", "c"])
        first.lay([leaf(191, "d")])
        first.lay([leaf(191, "e")])

        let next = try memory()
        XCTAssertEqual(next.leaf(of: 191), leaf(191, "e"))
        XCTAssertNil(next.leaf(of: 100))
        XCTAssertNil(next.leaf(of: 192))
        XCTAssertEqual(next.past(before: 192), ["b", "c", "e"])
    }

    @MainActor
    func testTheDaysAheadArePickedAgainAndTheOnesGoneByStayKnown() throws {
        let memory = try memory()
        memory.lay([leaf(10, "a"), leaf(11, "b"), leaf(12, "c"), leaf(13, "d")])
        XCTAssertEqual(memory.leaf(of: 12)?.id, "c")
        XCTAssertEqual(memory.past(before: 12), ["a", "b"])
        memory.lay([leaf(12, "c"), leaf(13, "x"), leaf(14, "y")])
        XCTAssertEqual(memory.leaf(of: 13)?.id, "x")
        XCTAssertNil(memory.leaf(of: 11))
        XCTAssertEqual(memory.past(before: 14), ["a", "b", "c", "x"])
        memory.lay([])
        XCTAssertEqual(memory.leaf(of: 14)?.id, "y")
    }

    @MainActor
    func testANoIsKeptUntilItIsTakenBack() throws {
        try memory().dismiss("a", true)
        let memory = try memory()
        memory.dismiss("b", true)
        memory.dismiss("a", false)
        XCTAssertEqual(try self.memory().dismissed, ["b"])
    }
}
