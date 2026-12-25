import FlaccyCore
import Foundation
import XCTest

@testable import FlaccyEngine

/// Joining without a code, coming back after the library was erased, and following a server between its addresses.
final class ServerSyncJoinTests: XCTestCase {

    private static let home = URL(string: "https://home:4545")!
    private static let tailnet = URL(string: "http://tailnet:4545")!

    /// Lets `device` in the way a person's Allow does: the server knows its token before the engine hears of it.
    private func admission(_ server: FakeFlaccyServer, at url: URL, device: String = "tv", token: String = "secret", pin: String? = nil) -> ServerAdmission {
        server.locked { server.tokens[token] = (device, "user-1") }
        return ServerAdmission(
            baseURL: url, pin: pin, serverName: "Study", token: token, device: device, user: ServerUser(id: "user-1", name: "marcus", role: .member),
            incarnation: server.incarnation, serverTimeMs: 1_790_000_000_000
        )
    }

    private func device(_ server: FakeFlaccyServer) throws -> SyncDevice {
        try SyncDevice(server: server, transports: RoutedTransports(servers: ["home": server, "tailnet": server]))
    }

    func testAnAllowedDeviceSyncsWithoutEnrolling() async throws {
        let server = FakeFlaccyServer()
        try server.plantPlaylist(name: "Evening", songs: [])
        let tv = try device(server)
        let connection = try await tv.engine.join(admission(server, at: Self.home, pin: "p"), startSyncing: false)
        XCTAssertEqual(connection.deviceID, "tv")
        XCTAssertNil(connection.movedFrom)
        XCTAssertEqual(tv.tokens.token(serverID: "home:4545"), "secret")
        guard case .upToDate = await tv.settle() else { return XCTFail("not up to date") }
        XCTAssertEqual(try tv.playlistNames(), ["Evening"])
        XCTAssertEqual(server.callCount("enroll"), 0)
        XCTAssertEqual(tv.engine.connectedServer?.pin, "p")
    }

    func testJoiningTheSameServerAtAnotherAddressSaysWhereItWas() async throws {
        let server = FakeFlaccyServer()
        let tv = try device(server)
        _ = try await tv.engine.join(admission(server, at: Self.home), startSyncing: false)
        let again = try await tv.engine.join(admission(server, at: Self.tailnet, token: "second"), startSyncing: false)
        XCTAssertEqual(again.movedFrom, Self.home)
        XCTAssertNil(tv.tokens.token(serverID: "home:4545"))
        XCTAssertEqual(tv.tokens.token(serverID: "tailnet:4545"), "second")

        let same = try await tv.engine.join(admission(server, at: Self.tailnet, token: "third"), startSyncing: false)
        XCTAssertNil(same.movedFrom, "the same address is no move")
    }

    func testAnotherServerIsNotTheOldOneMoved() async throws {
        let first = FakeFlaccyServer()
        let second = FakeFlaccyServer()
        let tv = try SyncDevice(server: first, transports: RoutedTransports(servers: ["home": first, "tailnet": second]))
        _ = try await tv.engine.join(admission(first, at: Self.home), startSyncing: false)
        let other = try await tv.engine.join(admission(second, at: Self.tailnet), startSyncing: false)
        XCTAssertNil(other.movedFrom)
    }

    func testFollowingTheServerKeepsTheDeviceAndMovesTheToken() async throws {
        let server = FakeFlaccyServer()
        let tv = try device(server)
        _ = try await tv.engine.join(admission(server, at: Self.home, pin: "p"), startSyncing: false)
        guard case .upToDate = await tv.settle() else { return XCTFail("not up to date") }
        try await tv.engine.relocate(to: Self.tailnet, pin: nil)
        XCTAssertEqual(tv.engine.connectedServer?.url, Self.tailnet)
        XCTAssertEqual(tv.engine.connectedServer?.deviceID, "tv")
        XCTAssertNil(tv.engine.connectedServer?.pin)
        XCTAssertNil(tv.tokens.token(serverID: "home:4545"))
        XCTAssertEqual(tv.tokens.token(serverID: "tailnet:4545"), "secret")
        guard case .upToDate = await tv.settle() else { return XCTFail("not up to date after the move") }
    }

    func testAServerThatDoesNotKnowThisDeviceIsNotFollowed() async throws {
        let server = FakeFlaccyServer()
        let stranger = FakeFlaccyServer()
        let tv = try SyncDevice(server: server, transports: RoutedTransports(servers: ["home": server, "tailnet": stranger]))
        _ = try await tv.engine.join(admission(server, at: Self.home), startSyncing: false)
        do {
            try await tv.engine.relocate(to: Self.tailnet, pin: nil)
            XCTFail("followed a stranger")
        } catch {
            XCTAssertEqual(error as? ServerSyncError, .unauthorized)
        }
        XCTAssertEqual(tv.engine.connectedServer?.url, Self.home)
        XCTAssertEqual(tv.tokens.token(serverID: "home:4545"), "secret")
        XCTAssertNil(tv.tokens.token(serverID: "tailnet:4545"))
    }

    func testFollowingNeedsAServer() async throws {
        let tv = try device(FakeFlaccyServer())
        do {
            try await tv.engine.relocate(to: Self.tailnet, pin: nil)
            XCTFail("nothing to follow")
        } catch {
            XCTAssertEqual(error as? ServerSyncError, .notConnected)
        }
    }
}
