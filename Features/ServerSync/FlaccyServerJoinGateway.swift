import FlaccyCore
import Foundation

/// The app's side of `ServerJoinGateway`: one throwaway client an address, which trusts the server's key by the pin the server
/// said, or by the key it shows first.
nonisolated struct FlaccyServerJoinGateway: ServerJoinGateway {

    func hello(at address: ServerJoinAddress) async throws -> (hello: ServerHello, seenPin: String?) {
        let client = client(at: address)
        let hello = try await client.hello()
        return (hello, client.seenPin)
    }

    func ask(at address: ServerJoinAddress, _ ask: ServerJoinAsk) async throws -> ServerJoinTicket {
        try await client(at: address).askToJoin(ask)
    }

    func progress(at address: ServerJoinAddress, of ticket: ServerJoinTicket) async throws -> ServerJoinProgress {
        try await client(at: address, token: ticket.secret).joinProgress(request: ticket.request)
    }

    func withdraw(at address: ServerJoinAddress, _ ticket: ServerJoinTicket) async {
        try? await client(at: address, token: ticket.secret).withdrawJoin(request: ticket.request)
    }

    func pause(seconds: Double) async throws {
        try await Task.sleep(for: .seconds(seconds))
    }

    private func client(at address: ServerJoinAddress, token: String? = nil) -> FlaccyServerClient {
        FlaccyServerClient(baseURL: address.url, token: token, trust: .forAddress(address.url, pin: address.pin))
    }
}
