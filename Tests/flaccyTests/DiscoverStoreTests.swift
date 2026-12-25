import FlaccyCore
import XCTest
@testable import flaccy

/// Discover on the device, from its first question to a server on: what it picks, what it keeps and what it lets go of.
nonisolated final class DiscoverStoreTests: XCTestCase {

    @MainActor
    func testTheFirstOpenReadsWhatTheServerHasAndPicksAWeek() async throws {
        let rig = try await DiscoverRig()
        defer { rig.clear() }
        let store = rig.store()
        store.open()
        XCTAssertTrue(store.isReading)
        await store.settle()
        XCTAssertFalse(store.isReading)
        XCTAssertNil(store.failure)

        let edition = try XCTUnwrap(store.edition)
        XCTAssertTrue(edition.isWhole)
        XCTAssertEqual(edition.date, "2026-12-24")
        XCTAssertNotNil(edition.world.place("Q99"), "the day's feed lies over the catalogue")
        XCTAssertNotNil(edition.world.catalog.lists["bestsellers"], "and so do the charts")
        XCTAssertEqual(Set(store.person.owned.keys.map { edition.world.album($0).id }), ["Q11", "Q21", "Q31", "Q41"])

        let pick = try XCTUnwrap(store.pick)
        XCTAssertNil(store.person.owned[pick.album])
        XCTAssertEqual(store.leaf?.id, edition.world.album(pick.album).id)
        XCTAssertEqual(store.leaf?.because, pick.because.map { edition.world.catalog.artists[$0].name })
        let week = rig.memory.week
        XCTAssertEqual(week.map(\.day), (0..<Discover.Leaf.days).map { store.day.number + $0 })
        XCTAssertEqual(Set(week.map(\.id)).count, week.count, "no album comes twice in a week")

        let asked = rig.server.asked.count
        store.open()
        await store.settle()
        XCTAssertEqual(rig.server.asked.count, asked, "an answer stands for hours")
        store.open(anew: true)
        await store.settle()
        XCTAssertEqual(rig.server.asked.count, asked + 3, "unless the person asks")
        XCTAssertEqual(store.leaf?.id, week.first?.id)
    }

    @MainActor
    func testWithoutANetworkWhatIsKeptOpensWithTheSameAlbum() async throws {
        let rig = try await DiscoverRig()
        defer { rig.clear() }
        let first = rig.store()
        first.open()
        await first.settle()
        rig.server.stop()

        let next = rig.store()
        next.open()
        await next.settle()
        XCTAssertEqual(next.failure, .unreachable)
        XCTAssertEqual(next.edition?.isWhole, true)
        XCTAssertNotNil(next.pick)
        XCTAssertEqual(next.leaf, first.leaf)
    }

    @MainActor
    func testWithNothingKeptAndNobodyThereItSaysSo() async throws {
        let rig = try await DiscoverRig()
        defer { rig.clear() }
        rig.server.stop()
        let store = rig.store()
        store.open()
        await store.settle()
        XCTAssertNil(store.edition)
        XCTAssertNil(store.leaf)
        XCTAssertEqual(store.failure, .unreachable)
    }

    @MainActor
    func testTheChartsOfAnotherCountryStandInForOneThatHasNone() async throws {
        let rig = try await DiscoverRig()
        defer { rig.clear() }
        let store = rig.store(country: "fi")
        store.open()
        await store.settle()
        XCTAssertEqual(store.edition?.country, "us")
        XCTAssertEqual(rig.server.asked.filter { $0.contains("charts") }, ["/charts/fi.bin", "/charts/us.bin"])
    }

    @MainActor
    func testHomeHasItsWeekPickedAndTheCatalogueIsLetGoOf() async throws {
        let rig = try await DiscoverRig()
        defer { rig.clear() }
        let store = rig.store()
        XCTAssertNil(store.leaf)
        let told = expectation(forNotification: DiscoverStore.leafDidChange, object: store)
        store.stockHome(coversOf: 300)
        await store.settle()
        await fulfillment(of: [told], timeout: 2)
        XCTAssertNotNil(store.leaf)
        XCTAssertNil(store.edition, "nobody has opened Discover")
        XCTAssertEqual(store.person, Discover.Person())
        XCTAssertEqual(rig.memory.week.count, Int(Discover.Leaf.days))
        XCTAssertEqual(rig.server.asked.filter { $0.hasSuffix("/400x400bb.jpg") }.count, rig.memory.week.count, "every morning's cover is in")

        let asked = rig.server.asked.count
        store.stockHome(coversOf: 300)
        rig.now.addTimeInterval(24 * 60 * 60)
        store.stockHome(coversOf: 300)
        await store.settle()
        XCTAssertEqual(rig.server.asked.count, asked, "there is an album for tomorrow")
    }

    @MainActor
    func testACoverOnItsWayIsNotAskedForAgain() async throws {
        let rig = try await DiscoverRig()
        defer { rig.clear() }
        let store = rig.store()
        let told = expectation(forNotification: DiscoverStore.leafDidChange, object: store)
        store.stockHome(coversOf: 300)
        await fulfillment(of: [told], timeout: 5)
        for _ in 0..<20 {
            store.stockHome(coversOf: 300)
            try await Task.sleep(for: .milliseconds(1))
        }
        await store.settle()
        let covers = rig.server.asked.filter { $0.hasSuffix("/400x400bb.jpg") }
        XCTAssertEqual(covers.count, rig.memory.week.count)
        XCTAssertEqual(Set(covers).count, covers.count)
    }

    @MainActor
    func testACatalogueOnLoanStaysUntilNobodyHasItAnyMore() async throws {
        let rig = try await DiscoverRig()
        defer { rig.clear() }
        let first = rig.store()
        first.open()
        await first.settle()
        let asked = rig.server.asked.count

        let store = rig.store(looksAfterLoansEvery: .milliseconds(20))
        var page: NSObject? = NSObject()
        let lent = await store.lend(to: try XCTUnwrap(page))
        XCTAssertEqual(lent?.isWhole, true)
        XCTAssertEqual(rig.server.asked.count, asked, "what is kept is enough")
        XCTAssertEqual(store.person.owned.count, 4)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertNotNil(store.edition, "the page still shows it")
        page = nil
        for _ in 0..<100 where store.edition != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(store.edition)
        XCTAssertEqual(store.person, Discover.Person())
    }

    @MainActor
    func testAnArtistsPageOffersWhatTheLibraryLacks() async throws {
        let rig = try await DiscoverRig()
        defer { rig.clear() }
        let first = rig.store()
        first.open()
        await first.settle()

        let store = rig.store()
        let (page, stranger) = (DiscoverLacking(artist: "ROOK", mbid: { nil }, store: store), DiscoverLacking(artist: "Rook", mbid: { "artist-3" }, store: store))
        page.open()
        stranger.open()
        for _ in 0..<100 where page.shelf == nil || stranger.shelf == nil { try await Task.sleep(for: .milliseconds(20)) }
        let ids = { (page: DiscoverLacking) in page.shelf.map { shelf in shelf.albums.map { shelf.world.album($0).id } } }
        XCTAssertEqual(ids(page), ["Q99", "Q13", "Q12"], "the best first, without the one that is owned")
        XCTAssertEqual(ids(stranger), ["Q43", "Q42"], "an id says more than a name")

        store.dismiss("Q13", true)
        XCTAssertEqual(ids(page), ["Q99", "Q12"])
        store.dismiss("Q13", false)
        XCTAssertEqual(ids(page), ["Q99", "Q13", "Q12"])
    }

    @MainActor
    func testANoPutsAnotherAlbumInItsPlaceAndTakingItBackReturnsIt() async throws {
        let rig = try await DiscoverRig()
        defer { rig.clear() }
        let store = rig.store()
        store.stockHome(coversOf: 300)
        await store.settle()
        let first = try XCTUnwrap(store.leaf)

        store.dismiss(first.id, true)
        await store.settle()
        let second = try XCTUnwrap(store.leaf)
        XCTAssertNotEqual(second.id, first.id)
        XCTAssertFalse(rig.memory.week.contains { $0.id == first.id }, "it is not offered on another day either")
        XCTAssertNil(store.edition)

        store.open()
        await store.settle()
        XCTAssertEqual(store.leaf?.id, second.id)
        store.dismiss(first.id, false)
        await store.settle()
        XCTAssertEqual(store.leaf?.id, first.id)
        XCTAssertEqual(store.pick.map { store.edition?.world.album($0.album).id }, first.id)
        XCTAssertTrue(rig.memory.dismissed.isEmpty)
    }

    @MainActor
    func testTheDayTurnsAtFiveInTheMorning() async throws {
        let rig = try await DiscoverRig()
        defer { rig.clear() }
        rig.now = try DiscoverRig.moment(hour: 4, minute: 59)
        let store = rig.store()
        store.open()
        await store.settle()
        let week = rig.memory.week
        XCTAssertEqual(store.day.date, "2026-12-23")
        XCTAssertEqual(store.leaf, week[0])

        rig.now = try DiscoverRig.moment(hour: 5)
        XCTAssertEqual(store.leaf, week[1], "Home needs nothing opened for it")
        store.open()
        await store.settle()
        XCTAssertEqual(store.day.date, "2026-12-24")
        XCTAssertEqual(store.pick.map { store.edition?.world.album($0.album).id }, week[1].id)
        XCTAssertEqual(rig.memory.past(before: store.day.number), [week[0].id])
    }

    @MainActor
    func testALibraryThatChangesIsHeardAgain() async throws {
        let rig = try await DiscoverRig()
        defer { rig.clear() }
        let store = rig.store()
        store.open()
        await store.settle()
        rig.library.albums.append(DiscoverFixture.shelved(5, 1))
        NotificationCenter.default.post(name: Library.didUpdateNotification, object: nil)
        await store.settle()
        XCTAssertEqual(store.person.owned.count, 5)
    }

    @MainActor
    func testAnAlbumTheCatalogueInHandDoesNotHoldIsKnownByItsName() async throws {
        let rig = try await DiscoverRig()
        defer { rig.clear() }
        let store = rig.store()
        let owned = Discover.Album(id: "Q11", title: "First Rook", credit: "Rook")
        let other = Discover.Album(id: "Q12", title: "Second Rook", credit: "Rook")
        XCTAssertEqual(store.standing(of: owned), .owned)
        XCTAssertEqual(store.shelved(owned)?.title, "First Rook")
        XCTAssertEqual(store.standing(of: other), .none)
        XCTAssertNil(store.shelved(other))

        store.open()
        await store.settle()
        XCTAssertEqual(store.standing(of: owned), .owned)
        XCTAssertEqual(store.standing(of: Discover.Album(id: "a1", title: "First Heron", credit: "Heron")), .owned, "one only Apple's stores name")
        XCTAssertEqual(store.shelved(owned)?.tracks.count, 10)
    }

    @MainActor
    func testAnAlbumOwnedElsewhereIsNotOfferedAndCanBeTakenBack() async throws {
        let rig = try await DiscoverRig()
        defer { rig.clear() }
        let store = rig.store()
        store.open()
        await store.settle()
        let world = try XCTUnwrap(store.edition?.world)
        let day = try XCTUnwrap(store.pick).album
        let album = world.album(day)
        let unlisted = Discover.Album(id: "a77", title: "Nowhere Else", credit: "Nobody At All")
        store.want(album, true)

        let (undo, undoUnlisted) = (store.own(album, true), store.own(unlisted, true))
        XCTAssertEqual(store.standings(of: [album, unlisted]), [.held, .held])
        XCTAssertNotEqual(store.pick?.album, day, "the day's album is another")
        XCTAssertFalse(WantlistService.shared.wantedItems().contains { $0.title == album.title })
        let heard = await DiscoverListening(library: rig.library, dismissed: []).person(in: world)
        XCTAssertTrue(heard.held.contains(day), "it is known from what was written down")

        undo()
        undoUnlisted()
        XCTAssertEqual(store.standings(of: [album, unlisted]), [.wanted, .none])
        XCTAssertEqual(store.pick?.album, day)

        store.want(album, false)
        _ = store.own(album, true)
        let undoTakingBack = store.own(album, false)
        XCTAssertEqual(store.standing(of: album), .none)
        undoTakingBack()
        XCTAssertEqual(store.standing(of: album), .held)
        _ = store.own(album, false)
        await store.settle()
        XCTAssertFalse(WantlistService.shared.heldAlbums().contains { [album.title, unlisted.title].contains($0.title) })
    }

    @MainActor
    func testALineOfTheWantlistFindsItsAlbumAndItsArtist() async throws {
        let rig = try await DiscoverRig()
        defer { rig.clear() }
        let store = rig.store()
        XCTAssertNil(store.album(titled: "Second Rook", by: "Rook"), "there is no catalogue yet")
        XCTAssertNil(store.artist(named: "Rook"))

        store.open()
        await store.settle()
        XCTAssertEqual(store.album(titled: "SECOND ROOK (Deluxe Edition)", by: "Rook")?.id, "Q12")
        XCTAssertNil(store.album(titled: "Tenth Rook", by: "Rook"))
        XCTAssertEqual(store.artist(named: "heron").map { store.edition?.world.catalog.artists[$0].id }, "artist-1")
        XCTAssertNil(store.artist(named: "Nobody At All"))
    }

    @MainActor
    func testACopyTheWantlistWouldHaveCompletedIsToBeBettered() async throws {
        let rig = try await DiscoverRig()
        defer { rig.clear() }
        let store = rig.store()
        store.open()
        await store.settle()
        let world = try XCTUnwrap(store.edition?.world)
        let (owned, other) = (world.album(try XCTUnwrap(world.place("Q11"))), world.album(try XCTUnwrap(world.place("Q12"))))
        XCTAssertFalse(store.isToBeBettered(owned))

        for album in [owned, other] { WantlistService.shared.addManual(kind: .album, title: album.title, artist: album.credit, imageURL: nil) }
        XCTAssertTrue(store.isToBeBettered(owned))
        XCTAssertFalse(store.isToBeBettered(other), "one the library has not is wanted, not to be bettered")
        for album in [owned, other] { WantlistService.shared.setState(.dismissed, normKey: WantlistService.normKey(kind: .album, title: album.title, artist: album.credit)) }
        XCTAssertFalse(store.isToBeBettered(owned))
    }
}
