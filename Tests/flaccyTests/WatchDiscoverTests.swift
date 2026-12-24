import FlaccyCore
import XCTest
@testable import flaccy

/// What the watch is told of Discover, and what is asked for on it.
nonisolated final class WatchDiscoverTests: XCTestCase {

    @MainActor
    func testTheWatchHearsOfTheWeekAndTheTrendingAlbumsOnceTheLibraryIsKnown() async throws {
        let rig = try await DiscoverRig()
        defer { rig.clear() }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: rig.suite))
        let store = rig.store()
        let watch = WatchDiscover(store: store, library: rig.library, defaults: defaults)
        var tellings = 0
        watch.follow { tellings += 1 }
        store.open()
        await store.settle()
        XCTAssertGreaterThan(tellings, 0)
        XCTAssertNil(watch.wrist, "what is owned is not known while the library is still read")

        rig.library.hasSettledFirstLoad = true
        let wrist = try XCTUnwrap(watch.wrist)
        XCTAssertEqual(wrist.week, rig.memory.week)
        XCTAssertEqual(wrist.trending.map(\.id), ["Q99"])
        XCTAssertEqual(wrist.today(at: rig.now, secondsFromGMT: TimeZone.current.secondsFromGMT()), store.leaf)

        let next = WatchDiscover(store: rig.store(), library: rig.library, defaults: defaults)
        XCTAssertEqual(next.wrist, wrist, "with no catalogue in hand the watch is told the same")
    }

    @MainActor
    func testAWishFromTheWatchIsOnTheWantlistUntilItIsTakenBack() async throws {
        let rig = try await DiscoverRig()
        defer { rig.clear() }
        rig.library.hasSettledFirstLoad = true
        let store = rig.store()
        let watch = WatchDiscover(store: store, library: rig.library, defaults: try XCTUnwrap(UserDefaults(suiteName: rig.suite)))
        watch.follow {}
        store.open()
        await store.settle()
        let wished = try XCTUnwrap(watch.wrist?.trending.first)

        watch.fulfil(Discover.Wish(album: wished, isWanted: true))
        XCTAssertEqual(store.standing(of: wished.album), .wanted)
        XCTAssertEqual(try XCTUnwrap(watch.wrist).place(of: wished.id), .wanted)
        watch.fulfil(Discover.Wish(album: wished, isWanted: false))
        XCTAssertEqual(store.standing(of: wished.album), .none)
        XCTAssertEqual(try XCTUnwrap(watch.wrist).place(of: wished.id), .none)
    }
}
