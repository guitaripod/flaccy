import FlaccyCore
import Foundation

/// Asking to join a server without a code, and answering the devices that ask (docs/server/PROTOCOL.md section 3.5).
extension FlaccyServerClient {

    static let requestsPath = "/devices/requests"
    /// How long the server holds a progress call back while nobody has answered.
    static let progressWaitSeconds = 25

    /// Asks to be let in; the server shows the question on the devices that already use it.
    func askToJoin(_ ask: ServerJoinAsk) async throws -> ServerJoinTicket {
        var call = try request("POST", Self.requestsPath, timeout: Self.probeTimeout)
        call.httpBody = try JSONEncoder().encode(ask)
        call.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await decode(ServerJoinTicket.self, from: call)
    }

    /// What became of the question, held back by the server until somebody answers or the wait is over. The client's token is
    /// the ticket's secret.
    func joinProgress(request id: String, waitSeconds: Int = progressWaitSeconds) async throws -> ServerJoinProgress {
        try await decode(ServerJoinProgress.self, from: request(
            "GET", "\(Self.requestsPath)/\(Self.escaped(id))", query: [URLQueryItem(name: "wait", value: String(waitSeconds))],
            timeout: TimeInterval(waitSeconds) + 10
        ))
    }

    /// Takes the question back, so nobody is asked about a device that no longer wants in.
    func withdrawJoin(request id: String) async throws {
        _ = try await send(request("DELETE", "\(Self.requestsPath)/\(Self.escaped(id))", timeout: Self.probeTimeout))
    }

    /// The devices waiting for an answer, for a device that may give one.
    func waitingDevices() async throws -> [ServerWaitingDevice] {
        try await decode(ServerWaitingReply.self, from: request("GET", Self.requestsPath, timeout: Self.probeTimeout)).requests
    }

    func answerWaitingDevice(id: String, allow: Bool) async throws {
        _ = try await send(request("POST", "\(Self.requestsPath)/\(Self.escaped(id))/\(allow ? "allow" : "deny")", timeout: Self.probeTimeout))
    }
}
