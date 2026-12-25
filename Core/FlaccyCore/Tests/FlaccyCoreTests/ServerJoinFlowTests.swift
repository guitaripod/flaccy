import XCTest

@testable import FlaccyCore

final class ServerJoinFlowTests: XCTestCase {

    private static let home = ServerJoinAddress(url: URL(string: "https://192.168.1.10:4545")!)
    private static let tailnet = ServerJoinAddress(url: URL(string: "http://100.64.0.7:4545")!)
    private static let ticket = ServerJoinTicket(
        request: "r1", secret: "s1", code: "0781", expiresAtMs: 1_790_000_600_000, serverTimeMs: 1_790_000_000_000
    )
    private static let user = ServerUser(id: "u1", name: "marcus", role: .admin)

    private actor FakeGateway: ServerJoinGateway {
        private let hellos: [URL: Result<ServerHello, ServerSyncError>]
        private var script: [Result<ServerJoinProgress, ServerSyncError>]
        private let holdsForever: Bool
        private(set) var asked: [ServerJoinAddress] = []
        private(set) var withdrawn: [String] = []
        private(set) var pauses: [Double] = []

        init(
            hellos: [URL: Result<ServerHello, ServerSyncError>], script: [Result<ServerJoinProgress, ServerSyncError>] = [],
            holdsForever: Bool = false
        ) {
            self.hellos = hellos
            self.script = script
            self.holdsForever = holdsForever
        }

        func hello(at address: ServerJoinAddress) async throws -> (hello: ServerHello, seenPin: String?) {
            let hello = try (hellos[address.url] ?? .failure(.offline("nobody there"))).get()
            return (hello, address.url.scheme == "https" ? "seen" : nil)
        }

        func ask(at address: ServerJoinAddress, _ ask: ServerJoinAsk) async throws -> ServerJoinTicket {
            asked.append(address)
            return ServerJoinFlowTests.ticket
        }

        func progress(at address: ServerJoinAddress, of ticket: ServerJoinTicket) async throws -> ServerJoinProgress {
            if holdsForever { try await Task.sleep(for: .seconds(60)) }
            return try script.isEmpty ? ServerJoinProgress(status: .expired, serverTimeMs: 0) : script.removeFirst().get()
        }

        func withdraw(at address: ServerJoinAddress, _ ticket: ServerJoinTicket) async { withdrawn.append(ticket.request) }
        func pause(seconds: Double) async throws { pauses.append(seconds) }
    }

    private final class Moments: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [ServerJoinFlow.Moment] = []
        var all: [ServerJoinFlow.Moment] { lock.withLock { stored } }
        func add(_ moment: ServerJoinFlow.Moment) { lock.withLock { stored.append(moment) } }
    }

    private func hello(features: [String] = ["sync", "requests"], protocols: [Int] = [1]) -> ServerHello {
        ServerHello(
            protocols: protocols, server: ServerInfo(name: "Study", version: "1.9.0", schema: 1), features: features, mode: "easy",
            serverTimeMs: 1_790_000_000_000, incarnation: "i"
        )
    }

    private var allowed: ServerJoinProgress {
        ServerJoinProgress(
            status: .allowed, device: "d1", user: Self.user, incarnation: "i",
            reach: ServerReach(url: "http://study:4545", alternates: ["https://192.168.1.10:4545"], pin: "told"), serverTimeMs: 7
        )
    }

    private static func join(
        _ gateway: FakeGateway, _ candidates: [ServerJoinAddress] = [home], moments: Moments = Moments()
    ) async -> ServerJoinFlow.Outcome {
        await ServerJoinFlow(gateway: gateway).join(
            candidates: candidates, knownName: "arch", as: ServerJoinAsk(name: "Living Room", platform: "tvos")
        ) { moments.add($0) }
    }

    func testAnAllowedDeviceIsAdmittedWithTheSecretAsItsToken() async {
        let waiting = ServerJoinProgress(status: .waiting, serverTimeMs: 1)
        let gateway = FakeGateway(hellos: [Self.home.url: .success(hello())], script: [.success(waiting), .success(waiting), .success(allowed)])
        let moments = Moments()
        guard case .admitted(let admission, let reach) = await Self.join(gateway, moments: moments) else { return XCTFail("not admitted") }
        XCTAssertEqual(admission.token, "s1")
        XCTAssertEqual(admission.device, "d1")
        XCTAssertEqual(admission.user, Self.user)
        XCTAssertEqual(admission.serverName, "Study")
        XCTAssertEqual(admission.baseURL, Self.home.url)
        XCTAssertEqual(admission.pin, "seen", "the key the server showed is the one it is trusted by")
        XCTAssertEqual(reach?.url, "http://study:4545")
        XCTAssertEqual(moments.all, [.named("Study"), .waiting(Self.ticket, server: "Study")])
    }

    func testTheNextAddressIsTriedOnlyWhileNothingAnswers() async {
        let gateway = FakeGateway(hellos: [Self.tailnet.url: .success(hello())], script: [.success(allowed)])
        guard case .admitted(let admission, _) = await Self.join(gateway, [Self.home, Self.tailnet]) else { return XCTFail("not admitted") }
        XCTAssertEqual(admission.baseURL, Self.tailnet.url)
        let asked = await gateway.asked
        XCTAssertEqual(asked.map(\.url), [Self.tailnet.url])

        let refusing = FakeGateway(hellos: [Self.home.url: .failure(.unauthorized), Self.tailnet.url: .success(hello())])
        guard case .failed = await Self.join(refusing, [Self.home, Self.tailnet]) else { return XCTFail("an answer, even a bad one, is the server's") }
    }

    func testNobodyAnsweringNamesTheServerThatWasPicked() async {
        let result = await Self.join(FakeGateway(hellos: [:]), [Self.home, Self.tailnet])
        XCTAssertEqual(result, .failed(.unreachable(server: "arch")))
    }

    func testAServerFromBeforeQuestionsTakesACodeAndIsNeverAsked() async {
        let gateway = FakeGateway(hellos: [Self.home.url: .success(hello(features: ["sync"]))])
        let result = await Self.join(gateway)
        XCTAssertEqual(result, .needsCode(server: "Study", address: ServerJoinAddress(url: Self.home.url, pin: "seen")))
        let asked = await gateway.asked
        XCTAssertTrue(asked.isEmpty)
    }

    func testAServerThisAppCannotSpeakToSaysWhichOfTheTwoIsOld() async {
        let newer = await Self.join(FakeGateway(hellos: [Self.home.url: .success(hello(protocols: [2]))]))
        XCTAssertEqual(newer, .failed(.appTooOld(server: "Study")))
        let older = await Self.join(FakeGateway(hellos: [Self.home.url: .success(hello(features: ["requests"]))]))
        XCTAssertEqual(older, .failed(.serverTooOld))
    }

    func testRefusedAndForgottenQuestionsEndTheWait() async {
        let denied = await Self.join(FakeGateway(
            hellos: [Self.home.url: .success(hello())], script: [.success(ServerJoinProgress(status: .denied, serverTimeMs: 1))]
        ))
        XCTAssertEqual(denied, .denied(server: "Study"))
        let expired = await Self.join(FakeGateway(
            hellos: [Self.home.url: .success(hello())], script: [.success(ServerJoinProgress(status: .expired, serverTimeMs: 1))]
        ))
        XCTAssertEqual(expired, .expired(server: "Study"))
        let forgotten = await Self.join(FakeGateway(
            hellos: [Self.home.url: .success(hello())], script: [.failure(.refused(status: 404, code: "not_found"))]
        ))
        XCTAssertEqual(forgotten, .expired(server: "Study"), "a server that restarted no longer knows the question")
    }

    func testAnAnswerWithoutADeviceIsNotAPlaceOnTheServer() async {
        let gateway = FakeGateway(
            hellos: [Self.home.url: .success(hello())], script: [.success(ServerJoinProgress(status: .allowed, serverTimeMs: 1))]
        )
        let result = await Self.join(gateway)
        XCTAssertEqual(result, .failed(.other(server: "Study")))
    }

    func testLostCallsAreRepeatedUntilTheServerCountsAsGone() async {
        let lost = Result<ServerJoinProgress, ServerSyncError>.failure(.timedOut)
        let patient = FakeGateway(
            hellos: [Self.home.url: .success(hello())],
            script: Array(repeating: lost, count: ServerJoinFlow.patience) + [.success(allowed)]
        )
        guard case .admitted = await Self.join(patient) else { return XCTFail("given up too early") }
        let pauses = await patient.pauses
        XCTAssertEqual(pauses, Array(repeating: ServerJoinFlow.retryPause, count: ServerJoinFlow.patience))

        let gone = FakeGateway(
            hellos: [Self.home.url: .success(hello())], script: Array(repeating: lost, count: ServerJoinFlow.patience + 1)
        )
        let result = await Self.join(gone)
        XCTAssertEqual(result, .failed(.unreachable(server: "Study")))
    }

    func testAServerThatAnswersAtOnceIsAskedAtABreathsPace() async {
        let waiting = Result<ServerJoinProgress, ServerSyncError>.success(ServerJoinProgress(status: .waiting, serverTimeMs: 1))
        let gateway = FakeGateway(hellos: [Self.home.url: .success(hello())], script: [waiting, waiting, .success(allowed)])
        guard case .admitted = await Self.join(gateway) else { return XCTFail("the answer was missed") }
        let pauses = await gateway.pauses
        XCTAssertEqual(pauses, [ServerJoinFlow.breath, ServerJoinFlow.breath])
    }

    func testLeavingThePageTakesTheQuestionBack() async {
        let gateway = FakeGateway(hellos: [Self.home.url: .success(hello())], holdsForever: true)
        let asking = Task { await Self.join(gateway) }
        while await gateway.asked.isEmpty { await Task.yield() }
        asking.cancel()
        let result = await asking.value
        XCTAssertEqual(result, .cancelled)
        let withdrawn = await gateway.withdrawn
        XCTAssertEqual(withdrawn, ["r1"])
    }
}

final class ServerAddressBookTests: XCTestCase {

    private func address(_ url: String, pin: String? = nil) -> ServerJoinAddress {
        ServerJoinAddress(url: URL(string: url)!, pin: pin)
    }

    func testTheAddressInUseComesFirstAndNoneIsKeptTwice() {
        let book = ServerAddressBook(
            joined: address("https://192.168.1.10:4545", pin: "p"), others: [address("https://192.168.1.10:4545"), address("http://study:4545")],
            reach: ServerReach(url: "http://100.64.0.7:4545", alternates: ["http://study:4545", "https://10.0.0.2:4545"], pin: "other")
        )
        XCTAssertEqual(book.addresses.map(\.url.absoluteString), [
            "https://192.168.1.10:4545", "http://study:4545", "http://100.64.0.7:4545", "https://10.0.0.2:4545",
        ])
        XCTAssertEqual(book.addresses.last?.pin, "p", "every address of one server shows the same key")
        XCTAssertEqual(book.others(than: URL(string: "http://study:4545")!).count, 3)
    }

    func testWhatIsRememberedComesBackAsItWas() throws {
        let book = ServerAddressBook([address("https://192.168.1.10:4545", pin: "p"), address("http://study:4545")])
        XCTAssertEqual(try JSONDecoder().decode(ServerAddressBook.self, from: JSONEncoder().encode(book)), book)
    }
}

final class ServerWaitingDeviceTests: XCTestCase {

    private func frame(_ text: String) throws -> PlayOnJSON {
        try JSONDecoder().decode(PlayOnJSON.self, from: Data(text.utf8))
    }

    func testTheWaitingDevicesOfAFrameAreReadAndUnreadableOnesLeftOut() throws {
        let waiting = try XCTUnwrap(ServerWaitingDevice.waiting(in: frame(#"""
        {"t":"requests","waiting":[
          {"id":"a","name":"Living Room","platform":"tvos","code":"0781","createdAtMs":5,"expiresAtMs":600005,"more":true},
          {"id":"b","platform":"tvos"}
        ]}
        """#)))
        XCTAssertEqual(waiting, [
            ServerWaitingDevice(id: "a", name: "Living Room", platform: "tvos", code: "0781", createdAtMs: 5, expiresAtMs: 600_005),
        ])
    }

    func testNobodyWaitingIsAnAnswerAndAnotherFrameIsNot() throws {
        XCTAssertEqual(try ServerWaitingDevice.waiting(in: frame(#"{"t":"requests","waiting":[]}"#)), [])
        XCTAssertNil(try ServerWaitingDevice.waiting(in: frame(#"{"t":"poke","head":4}"#)))
    }

    func testSecretsNeverReachALog() {
        let ticket = ServerJoinTicket(request: "r1", secret: "hush", code: "0781", expiresAtMs: 2_000, serverTimeMs: 500)
        XCTAssertFalse("\(ticket)".contains("hush"))
        XCTAssertEqual(ticket.secondsLeft, 1.5)
    }
}
