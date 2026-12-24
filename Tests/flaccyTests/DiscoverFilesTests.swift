import FlaccyCore
import XCTest
@testable import flaccy

/// What Discover keeps on disk and what it asks the network for.
nonisolated final class DiscoverFilesTests: XCTestCase {

    private var folder = DiscoverFixture.folder()

    override func setUp() {
        folder = DiscoverFixture.folder()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func client(_ server: LoopbackServer) -> DiscoverClient {
        let address = URL(string: "http://127.0.0.1:\(server.port)")
        return DiscoverClient(baseURL: address, covers: address)
    }

    func testAFileIsKeptWithItsTagAndAskedForAgainByIt() async throws {
        let server = try LoopbackServer { DiscoverFixture.answer($0.path) }
        await server.start()
        defer { server.stop() }
        let files = DiscoverFiles(client: client(server), folder: folder)
        let kept = await files.kept(.catalog)
        XCTAssertNil(kept)

        let fresh = try await files.renewed(.catalog)
        XCTAssertEqual(fresh, Data(DiscoverFixture.catalog.utf8))
        let again = try await files.renewed(.catalog)
        XCTAssertNil(again, "what is kept still stands")
        XCTAssertEqual(server.asked, ["/v1/discover/catalog", "/v1/discover/catalog"])
        XCTAssertFalse(server.requests[0].lowercased().contains("if-none-match"))

        let next = DiscoverFiles(client: client(server), folder: folder)
        let held = await next.kept(.catalog)
        XCTAssertEqual(held.map { Data($0) }, Data(DiscoverFixture.catalog.utf8))
        await next.forget(.catalog)
        let whole = try await next.renewed(.catalog)
        XCTAssertNotNil(whole, "without a tag it comes whole again")
    }

    func testWhatIsMissingIsNoFailureAndAServerInTroubleLeavesWhatIsKept() async throws {
        let isDown = Switch()
        let server = try LoopbackServer { request in
            isDown.isOn ? LoopbackServer.Answer(status: 503, body: "{}") : DiscoverFixture.answer(request.path)
        }
        await server.start()
        let files = DiscoverFiles(client: client(server), folder: folder)
        let nowhere = try await files.renewed(.charts("fi"))
        XCTAssertNil(nowhere)
        _ = try await files.renewed(.charts("us"))

        isDown.isOn = true
        do {
            _ = try await files.renewed(.charts("us"))
            XCTFail("a server that says 503 has not answered")
        } catch {
            XCTAssertEqual(error, .server(503))
        }
        server.stop()
        do {
            _ = try await files.renewed(.charts("us"))
            XCTFail("nobody is there")
        } catch {
            XCTAssertEqual(error, .unreachable)
        }
        let kept = await files.kept(.charts("us"))
        XCTAssertEqual(kept.map { Data($0) }, Data(DiscoverFixture.charts.utf8))
    }

    func testACoverIsFetchedOnceForEachSizeAndOneThatIsNoPictureIsNotKept() async throws {
        let server = try LoopbackServer { request in
            request.path.contains("abcdef77") ? LoopbackServer.Answer(type: "image/png", body: "not a picture") : DiscoverFixture.answer(request.path)
        }
        await server.start()
        defer { server.stop() }
        let covers = DiscoverCovers(client: client(server), folder: folder)
        let arts = [DiscoverFixture.art(0, 0), DiscoverFixture.art(7, 7), ""]
        let before = await covers.missing(arts, pixels: 300)
        XCTAssertEqual(before, Array(arts.prefix(2)), "an album without a cover has none to bring in")

        for art in arts {
            let cover = await covers.cover(art, pixels: 300)
            XCTAssertEqual(cover?.width, art == arts[0] ? 40 : nil)
        }
        XCTAssertNotNil(covers.held(arts[0], pixels: 300))
        let after = await covers.missing(arts, pixels: 300)
        XCTAssertEqual(after, [arts[1]])
        let larger = await covers.missing([arts[0]], pixels: 900)
        XCTAssertEqual(larger, [arts[0]], "a wider one is another picture")

        let next = DiscoverCovers(client: client(server), folder: folder)
        let kept = await next.cover(arts[0], pixels: 300)
        XCTAssertEqual(kept?.width, 40)
        XCTAssertEqual(server.asked.count, 2, "one question for each of the two, and none for the one kept")
        XCTAssertTrue(server.asked[0].hasSuffix("/400x400bb.jpg"), server.asked[0])
    }
}

/// Something a test turns on while a server's queue reads it.
nonisolated final class Switch: @unchecked Sendable {
    private let lock = NSLock()
    private var state = false

    var isOn: Bool {
        get { lock.withLock { state } }
        set { lock.withLock { state = newValue } }
    }
}
