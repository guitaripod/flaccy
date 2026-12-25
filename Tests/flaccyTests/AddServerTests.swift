import FlaccyCore
import XCTest
@testable import flaccy

/// Adding a server the way the sheet does, against a real one on this device's own address.
nonisolated final class AddServerTests: XCTestCase {

    private enum Kind { case navidrome, jellyfin, subfin, website }

    private static func envelope(_ status: String, type: String, code: Int? = nil) -> String {
        let error = code.map { #","error":{"code":\#($0),"message":"no"}"# } ?? ""
        return #"{"subsonic-response":{"status":"\#(status)","version":"1.16.1","type":"\#(type)","serverVersion":"1.2.3 (abc)","openSubsonic":true\#(error)}}"#
    }

    private static func answer(_ request: URLComponents, as kind: Kind) -> LoopbackServer.Answer? {
        let isSigned = request.queryItems?.contains { $0.name == "u" } ?? false
        switch (kind, request.path) {
        case (.navidrome, let path) where path.hasPrefix("/rest/"):
            return .init(body: isSigned ? envelope("ok", type: "navidrome") : envelope("failed", type: "navidrome", code: 10))
        case (.subfin, let path) where path.hasPrefix("/rest/"):
            return .init(body: envelope("failed", type: "subfin-plugin", code: isSigned ? 40 : 10))
        case (.jellyfin, "/System/Info/Public"):
            return .init(body: #"{"ProductName":"Jellyfin Server","Version":"12.0.1"}"#)
        case (.website, _):
            return .init(type: "text/html", body: "<html>hello</html>")
        default:
            return nil
        }
    }

    private func server(_ kind: Kind, answering: @escaping @Sendable (URLComponents) -> Void = { _ in }) async throws -> LoopbackServer {
        let server = try LoopbackServer { request in
            answering(request)
            return Self.answer(request, as: kind)
        }
        await server.start()
        addTeardownBlock { server.stop() }
        return server
    }

    private func emptyLibrary() throws -> DatabaseManager {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    @MainActor private func form(_ address: String) -> AddServerViewModel {
        let form = AddServerViewModel()
        form.address = address
        form.username = "ana"
        form.password = "pw"
        return form
    }

    @MainActor private func tested(_ address: String) async -> AddServerViewModel {
        let form = form(address)
        await form.test(using: RemoteServersViewModel())
        return form
    }

    @MainActor private func problem(testing address: String) async -> AddServerViewModel.FormProblem? {
        guard case .failed(let problem) = await tested(address).testState else { return nil }
        return problem
    }

    @MainActor func testAPageCopiedFromTheBrowserFindsTheServerAndFillsInItsAddress() async throws {
        let port = try await server(.navidrome).port

        let form = await tested("127.0.0.1:\(port)/app/#/album/all")

        XCTAssertEqual(form.testState, .passed("Navidrome 1.2.3 \u{00B7} OpenSubsonic\nFound at http://127.0.0.1:\(port)".dotsKept))
        XCTAssertEqual(form.address, "http://127.0.0.1:\(port)")
    }

    @MainActor func testAnAddressThatIsRightIsLeftAsTyped() async throws {
        let typed = "HTTP://127.0.0.1:\(try await server(.navidrome).port)/rest/"

        let form = await tested(typed)

        XCTAssertEqual(form.testState, .passed("Navidrome 1.2.3 \u{00B7} OpenSubsonic".dotsKept))
        XCTAssertEqual(form.address, typed)
    }

    @MainActor func testAJellyfinWithoutItsPluginSaysHowToAddIt() async throws {
        let port = try await server(.jellyfin).port

        let problem = await problem(testing: "http://127.0.0.1:\(port)/web/index.html#/home")

        XCTAssertEqual(problem, .init(.jellyfinWithoutSubfin(host: "127.0.0.1")))
        XCTAssertEqual(problem?.help?.url.host, "github.com")
    }

    @MainActor func testAJellyfinPasswordTypedForThePluginLeadsToItsPage() async throws {
        let port = try await server(.subfin).port

        let problem = await problem(testing: "127.0.0.1:\(port)")

        XCTAssertEqual(problem?.help?.url.absoluteString, "http://127.0.0.1:\(port)/subfin/")
        XCTAssertTrue(problem?.message.contains("Subfin") == true)
    }

    @MainActor func testAnotherWebsiteIsNoMusicServer() async throws {
        let port = try await server(.website).port

        let withScheme = await problem(testing: "http://127.0.0.1:\(port)")
        let without = await problem(testing: "127.0.0.1:\(port)")

        XCTAssertEqual(withScheme, .init(.notSubsonic(host: "127.0.0.1")))
        XCTAssertEqual(without, .init(.notSubsonic(host: "127.0.0.1")))
    }

    @MainActor func testAnAddressChangedDuringTheTestIsNotOverwrittenByItsAnswer() async throws {
        let form = form("127.0.0.1:\(try await server(.navidrome).port)/app")
        let test = Task { await form.test(using: RemoteServersViewModel()) }
        while form.testState != .testing { await Task.yield() }

        form.address = "music.example.com"
        await test.value

        XCTAssertEqual(form.testState, .idle)
        XCTAssertEqual(form.address, "music.example.com")
    }

    @MainActor func testTheAnswerToAnEarlierTestSaysNothingAboutALaterOne() async throws {
        let mayAnswer = DispatchSemaphore(value: 0)
        let right = try await server(.navidrome) { _ in
            mayAnswer.wait()
            mayAnswer.signal()
        }.port
        let wrong = try await server(.website).port
        let form = form("127.0.0.1:\(right)/app")
        let first = Task { await form.test(using: RemoteServersViewModel()) }
        while form.testState != .testing { await Task.yield() }

        form.address = "http://127.0.0.1:\(wrong)"
        await form.test(using: RemoteServersViewModel())
        XCTAssertEqual(form.testState, .failed(.init(.notSubsonic(host: "127.0.0.1"))))
        mayAnswer.signal()
        await first.value

        XCTAssertEqual(form.testState, .failed(.init(.notSubsonic(host: "127.0.0.1"))))
        XCTAssertEqual(form.address, "http://127.0.0.1:\(wrong)")
    }

    @MainActor func testAServerIsStoredOnceUnderTheAddressItWasFoundAt() async throws {
        let port = try await server(.navidrome).port
        let secrets = RemoteCredentialStore(backend: MemoryRemoteSecrets())
        let servers = RemoteServers(database: try emptyLibrary(), credentialStore: secrets)

        let first = try await servers.add(address: "127.0.0.1:\(port)/app/#/", authentication: .password(username: "ana", password: "old"))
        let second = try await servers.add(address: "http://127.0.0.1:\(port)", authentication: .password(username: "ana", password: "new"))

        let stored = try await servers.list()
        XCTAssertEqual(stored.map(\.baseURL), ["http://127.0.0.1:\(port)"])
        XCTAssertEqual(first.id, second.id)
        XCTAssertEqual(secrets.secret(for: first.id), "new")
    }

    @MainActor func testAHostTypedInOtherLettersIsTheSameServer() async throws {
        let port = try await server(.navidrome).port
        let servers = RemoteServers(database: try emptyLibrary(), credentialStore: RemoteCredentialStore(backend: MemoryRemoteSecrets()))

        let first = try await servers.add(address: "http://LocalHost:\(port)", authentication: .password(username: "ana", password: "pw"))
        let second = try await servers.add(address: "http://localhost:\(port)", authentication: .password(username: "ana", password: "pw"))

        XCTAssertEqual(first.id, second.id)
    }

    @MainActor func testTheSameServerAddedTwiceAtOnceIsOneRow() async throws {
        let port = try await server(.navidrome).port
        let servers = RemoteServers(database: try emptyLibrary(), credentialStore: RemoteCredentialStore(backend: MemoryRemoteSecrets()))
        let account = RemoteAuthentication.password(username: "ana", password: "pw")

        async let first = servers.add(address: "http://127.0.0.1:\(port)", authentication: account)
        async let second = servers.add(address: "http://127.0.0.1:\(port)", authentication: account)
        let ids = try await [first.id, second.id]

        XCTAssertEqual(ids[0], ids[1])
        let stored = try await servers.list()
        XCTAssertEqual(stored.count, 1)
    }

    @MainActor func testAServerAtAnotherOfItsAddressesKeepsItsRow() async throws {
        let home = try await server(.navidrome).port
        let away = try await server(.navidrome).port
        let secrets = RemoteCredentialStore(backend: MemoryRemoteSecrets())
        let servers = RemoteServers(database: try emptyLibrary(), credentialStore: secrets)
        let added = try await servers.add(
            address: "http://127.0.0.1:\(home)", name: "Study", authentication: .password(username: "ana", password: "pw")
        )

        try await servers.relocate(id: added.id, to: XCTUnwrap(URL(string: "http://127.0.0.1:\(away)")), pin: nil, secret: "new")

        let stored = try await servers.list()
        let moved = try XCTUnwrap(stored.first)
        XCTAssertEqual(moved.id, added.id)
        XCTAssertEqual(moved.name, "Study")
        XCTAssertEqual(moved.baseURL, "http://127.0.0.1:\(away)")
        XCTAssertEqual(secrets.secret(for: added.id), "new")
    }

    @MainActor func testAServerStaysWhereItWasWhenNothingAnswersAtTheOtherAddress() async throws {
        let home = try await server(.navidrome).port
        let silent = try await server(.website).port
        let secrets = RemoteCredentialStore(backend: MemoryRemoteSecrets())
        let servers = RemoteServers(database: try emptyLibrary(), credentialStore: secrets)
        let added = try await servers.add(address: "http://127.0.0.1:\(home)", authentication: .password(username: "ana", password: "pw"))
        let other = try XCTUnwrap(URL(string: "http://127.0.0.1:\(silent)"))

        do {
            try await servers.relocate(id: added.id, to: other, pin: nil, secret: "new")
            XCTFail("moved to a page that is no server")
        } catch {}

        let stored = try await servers.list()
        XCTAssertEqual(stored.map(\.baseURL), ["http://127.0.0.1:\(home)"])
        XCTAssertEqual(secrets.secret(for: added.id), "pw")
    }

    @MainActor func testAFormPutAwayWhileTheServerIsAskedAddsNothing() async throws {
        let isAsked = expectation(description: "the server is asked with the password")
        isAsked.assertForOverFulfill = false
        let mayAnswer = DispatchSemaphore(value: 0)
        let port = try await server(.navidrome) { request in
            guard request.queryItems?.contains(where: { $0.name == "u" }) == true else { return }
            isAsked.fulfill()
            mayAnswer.wait()
            mayAnswer.signal()
        }.port
        let servers = RemoteServers(database: try emptyLibrary(), credentialStore: RemoteCredentialStore(backend: MemoryRemoteSecrets()))

        let adding = Task { try await servers.add(address: "127.0.0.1:\(port)", authentication: .password(username: "ana", password: "pw")) }
        await fulfillment(of: [isAsked], timeout: 10)
        adding.cancel()
        mayAnswer.signal()

        guard case .failure = await adding.result else { return XCTFail("the server was added") }
        let stored = try await servers.list()
        XCTAssertTrue(stored.isEmpty)
    }
}
