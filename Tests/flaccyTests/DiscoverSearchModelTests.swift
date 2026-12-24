import FlaccyCore
import XCTest
@testable import flaccy

/// What Discover's search says while catalogues and answers come and go.
nonisolated final class DiscoverSearchModelTests: XCTestCase {

    /// Apple's store, with one album the catalogue has and one it has not, for any words.
    private static let samples = DiscoverSamples(country: "us") { _ in
        Data(#"""
            {"results":[
                {"wrapperType":"collection","collectionId":1000,"collectionName":"First Rook","artistName":"Rook"},
                {"wrapperType":"collection","collectionId":7,"collectionName":"Rook at Night","artistName":"Somebody Else"}
            ]}
            """#.utf8)
    }

    @MainActor
    private func wait(until isSo: () -> Bool) async throws {
        for _ in 0..<150 where !isSo() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(isSo())
    }

    @MainActor
    private func ids(_ found: DiscoverSearchModel.Found) -> [String] {
        found.world.map { world in found.albums.map { world.album($0).id } } ?? []
    }

    @MainActor
    func testWordsTypedBeforeTheCatalogueCameInAreAnsweredOnceItDoes() async throws {
        let rig = try await DiscoverRig()
        defer { rig.clear() }
        let store = rig.store()
        let model = DiscoverSearchModel(store: store, samples: Self.samples)
        model.search(" rook ")
        XCTAssertEqual(model.text, "rook")
        XCTAssertTrue(model.isAsking)
        XCTAssertTrue(model.found.isEmpty)

        store.open()
        await store.settle()
        try await wait { model.found.edition?.id == store.edition?.id }
        XCTAssertEqual(Set(ids(model.found)), ["Q99", "Q11", "Q12", "Q13"])
        XCTAssertEqual(model.found.artists.map { model.found.world?.catalog.artists[$0].name }, ["Rook"])
        try await wait { !model.isAsking }
        XCTAssertEqual(model.found.elsewhere.map(\.title), ["Rook at Night"], "what the catalogue has is not said twice")
    }

    @MainActor
    func testAnotherCatalogueAnswersTheSameWordsAgain() async throws {
        let rig = try await DiscoverRig()
        defer { rig.clear() }
        let kept = rig.store()
        kept.open()
        await kept.settle()

        let store = rig.store(looksAfterLoansEvery: .milliseconds(20))
        let model = DiscoverSearchModel(store: store, samples: Self.samples)
        var loan: NSObject? = NSObject()
        let first = await store.lend(to: try XCTUnwrap(loan))
        model.search("rook")
        try await wait { model.found.edition?.id == first?.id }
        loan = nil
        try await wait { store.edition == nil }
        XCTAssertEqual(ids(model.found).count, 4, "an answer keeps the catalogue its places are in")

        store.open()
        await store.settle()
        XCTAssertNotEqual(store.edition?.id, first?.id)
        try await wait { model.found.edition?.id == store.edition?.id }
        XCTAssertEqual(Set(ids(model.found)), ["Q99", "Q11", "Q12", "Q13"])
    }

    @MainActor
    func testNoWordsFindNothing() async throws {
        let rig = try await DiscoverRig()
        defer { rig.clear() }
        let store = rig.store()
        store.open()
        await store.settle()
        let model = DiscoverSearchModel(store: store, samples: Self.samples)
        model.search("oak")
        try await wait { !model.found.isEmpty }
        model.search("  ")
        XCTAssertTrue(model.found.isEmpty)
        XCTAssertFalse(model.isAsking)
    }
}
