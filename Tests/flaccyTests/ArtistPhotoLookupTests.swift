import FlaccyCore
import UIKit
import XCTest
@testable import flaccy

/// An artist's photo is looked up when it is gone for good, once, and never because its server did not answer.
nonisolated final class ArtistPhotoLookupTests: XCTestCase {

    private static let name = "Amber Vale"

    private struct Rig {
        let database: DatabaseManager
        let server: LoopbackServer
        let lookups: Counter
        let find: @Sendable () async -> PlatformImage?

        var record: EnrichmentRecord? {
            try? database.fetchEnrichmentRecord(scope: .artist, key: EnrichmentKey.artist(ArtistPhotoLookupTests.name))
        }

        var address: String? { (try? database.fetchArtist(name: ArtistPhotoLookupTests.name))?.imageURL }
    }

    /// A library that holds the photo at `/old`, a server that answers with `status` there and with a picture at `/new`, and
    /// the sources: `answer` says what the ones behind Apple Music find out of the server's own address.
    private func rig(
        old status: Int, appleMusic: Result<Data?, EnrichmentFailure> = .success(nil),
        answer: @escaping @Sendable (String) -> ArtistPhotoLookup.Answer
    ) async throws -> Rig {
        let picture = Self.picture()
        let server = try LoopbackServer { request in
            request.path == "/new" ? .init(type: "image/png", body: "", picture: picture) : .init(status: status, body: "")
        }
        await server.start()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock {
            server.stop()
            try? FileManager.default.removeItem(at: directory)
        }
        let database = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
        let home = "http://127.0.0.1:\(server.port)"
        let known = EnrichmentRecord(
            scope: .artist, key: EnrichmentKey.artist(Self.name), version: EnrichmentScope.artist.currentVersion,
            status: .satisfied, fields: [.artistImage]
        )
        try database.applyArtistEnrichment(
            name: Self.name, bio: "A singer.", imageURL: "\(home)/old", hasNoImage: false, musicBrainzID: nil, record: known
        )
        let lookups = Counter()
        let lookup = ArtistPhotoLookup(
            database: database, appleMusic: { _ throws(EnrichmentFailure) in try appleMusic.get() }
        ) { _, _ in
            lookups.add()
            return answer(home)
        }
        return Rig(database: database, server: server, lookups: lookups) { await lookup.photo(of: Self.name) }
    }

    private static func picture() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    private static func found(at address: String) -> ArtistPhotoLookup.Answer {
        ([.artistImage], nil, ArtistEnrichmentValues(bio: nil, imageURL: address, musicBrainzID: nil))
    }

    func testAPhotoThatMovedIsFoundWhereItIsNow() async throws {
        let rig = try await rig(old: 404) { Self.found(at: "\($0)/new") }
        let photo = await rig.find()
        XCTAssertNotNil(photo)
        XCTAssertEqual(rig.address?.hasSuffix("/new"), true)
        XCTAssertEqual(rig.record?.status, .satisfied)
        let again = await rig.find()
        XCTAssertNotNil(again)
        XCTAssertEqual(rig.lookups.count, 1)
    }

    func testAnAddressThatLeadsNowhereIsLetGoAndCountsAsAnAttempt() async throws {
        for answer in [
            { Self.found(at: "\($0)/old") }, { _ in ([], .notFound, .empty) },
        ] as [@Sendable (String) -> ArtistPhotoLookup.Answer] {
            let rig = try await rig(old: 404, answer: answer)
            for _ in 0..<3 {
                let photo = await rig.find()
                XCTAssertNil(photo)
            }
            XCTAssertNil(rig.address)
            XCTAssertEqual(rig.record?.status, .partial)
            XCTAssertEqual(rig.record?.attempts, 1)
            XCTAssertEqual(rig.record?.fields, [])
            XCTAssertEqual(rig.lookups.count, 1)
        }
    }

    func testAServerThatDoesNotAnswerSaysNothingAboutThePhoto() async throws {
        for status in [503, 511] {
            let rig = try await rig(old: status) { Self.found(at: "\($0)/new") }
            let photo = await rig.find()
            XCTAssertNil(photo)
            XCTAssertEqual(rig.address?.hasSuffix("/old"), true)
            XCTAssertEqual(rig.record?.status, .satisfied)
            XCTAssertEqual(rig.lookups.count, 0)
        }
    }

    func testAPhotoOnlyAppleMusicHasLeavesNoDeadAddressBehind() async throws {
        let rig = try await rig(old: 404, appleMusic: .success(Self.picture())) { _ in ([], .notFound, .empty) }
        let photo = await rig.find()
        XCTAssertNotNil(photo)
        XCTAssertNil(rig.address)
        XCTAssertEqual(rig.record?.status, .satisfied)
    }

    func testAppleMusicNotAnsweringLeavesTheArtistToBeAskedAboutSoon() async throws {
        for (silence, status, attempts) in [
            (EnrichmentFailure.transport, EnrichmentStatus.partial, 0), (.notFound, .partial, 1),
        ] {
            let rig = try await rig(old: 404, appleMusic: .failure(silence)) { _ in ([], .notFound, .empty) }
            let photo = await rig.find()
            XCTAssertNil(photo)
            XCTAssertEqual(rig.record?.status, status)
            XCTAssertEqual(rig.record?.attempts, attempts)
        }
    }

    func testNobodyAnsweringLeavesTheArtistAsTheyWere() async throws {
        let rig = try await rig(old: 404) { _ in ([], .transport, .empty) }
        let before = rig.record
        let photo = await rig.find()
        XCTAssertNil(photo)
        XCTAssertEqual(rig.record, before)
        XCTAssertEqual(rig.address?.hasSuffix("/old"), true)
    }
}

private nonisolated final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var count: Int { lock.withLock { value } }

    func add() {
        lock.withLock { value += 1 }
    }
}
