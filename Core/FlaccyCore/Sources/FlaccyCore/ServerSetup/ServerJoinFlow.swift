import Foundation

/// What asking to join needs from the app around it: the five calls of docs/server/PROTOCOL.md section 3.5, made at one address.
public protocol ServerJoinGateway: Sendable {
    /// Asks the server who it is; the answer comes with the pin of the key it showed.
    func hello(at address: ServerJoinAddress) async throws -> (hello: ServerHello, seenPin: String?)
    func ask(at address: ServerJoinAddress, _ ask: ServerJoinAsk) async throws -> ServerJoinTicket
    /// What became of the question; the server may hold the answer back for a while.
    func progress(at address: ServerJoinAddress, of ticket: ServerJoinTicket) async throws -> ServerJoinProgress
    func withdraw(at address: ServerJoinAddress, _ ticket: ServerJoinTicket) async
    func pause(seconds: Double) async throws
}

/// One address of a server and the pin its key is trusted by.
public struct ServerJoinAddress: Hashable, Sendable, Codable {
    public var url: URL
    public var pin: String?

    public init(url: URL, pin: String? = nil) {
        self.url = url
        self.pin = pin
    }
}

/// Joining a Flaccy Server without typing a code: the device asks, both screens show the same four digits, and a person allows
/// it from a device they already use. Only a device that shows a server its person can answer from ever waits, so a server that
/// is too old, too new or out of reach says so before anybody is asked.
public struct ServerJoinFlow: Sendable {

    /// What `hello` lists on a server that lets devices ask.
    public static let feature = "requests"
    /// The pause after a progress call the network lost, while the question itself still stands.
    static let retryPause = 2.0
    /// The breath between two calls the server answered, for one that does not hold its answer back.
    static let breath = 0.25
    /// Lost calls in a row before the server counts as gone.
    static let patience = 15

    public enum Moment: Sendable, Equatable {
        case named(String)
        case waiting(ServerJoinTicket, server: String)
    }

    public enum Outcome: Sendable, Equatable {
        case admitted(ServerAdmission, reach: ServerReach?)
        /// The server is older than asking; it still takes a code at this address.
        case needsCode(server: String, address: ServerJoinAddress)
        case denied(server: String)
        case expired(server: String)
        case failed(ServerSetupFailure)
        case cancelled
    }

    private let gateway: any ServerJoinGateway

    public init(gateway: any ServerJoinGateway) {
        self.gateway = gateway
    }

    /// Finds the first of `candidates` that answers, asks there, and waits. Cancelling the task takes the question back.
    public func join(
        candidates: [ServerJoinAddress], knownName: String, as ask: ServerJoinAsk, moment: @Sendable (Moment) -> Void
    ) async -> Outcome {
        var name = knownName
        do {
            let (reached, hello) = try await reach(candidates)
            if !hello.server.name.isEmpty { name = hello.server.name }
            moment(.named(name))
            if let failure = ServerSetupFlow.incompatibility(of: hello, server: name) { return .failed(failure) }
            guard hello.features.contains(Self.feature) else { return .needsCode(server: name, address: reached) }
            let ticket = try await gateway.ask(at: reached, ask)
            moment(.waiting(ticket, server: name))
            return try await answer(to: ticket, at: reached, server: name)
        } catch is CancellationError {
            return .cancelled
        } catch {
            return Task.isCancelled ? .cancelled : .failed(ServerSetupFailure(error: error, server: name))
        }
    }

    private func reach(_ candidates: [ServerJoinAddress]) async throws -> (ServerJoinAddress, ServerHello) {
        for (index, candidate) in candidates.enumerated() {
            do {
                let answer = try await gateway.hello(at: candidate)
                return (ServerJoinAddress(url: candidate.url, pin: candidate.pin ?? answer.seenPin), answer.hello)
            } catch let failure as ServerSyncError where failure.isUnreachable && index < candidates.count - 1 {
                try Task.checkCancellation()
            }
        }
        throw ServerSyncError.offline("no address")
    }

    private func answer(to ticket: ServerJoinTicket, at address: ServerJoinAddress, server: String) async throws -> Outcome {
        var lost = 0
        while true {
            do {
                try Task.checkCancellation()
                let progress = try await gateway.progress(at: address, of: ticket)
                lost = 0
                switch progress.status {
                case .waiting: try await gateway.pause(seconds: Self.breath)
                case .denied: return .denied(server: server)
                case .expired: return .expired(server: server)
                case .allowed:
                    guard let admission = Self.admission(progress, ticket: ticket, at: address, server: server) else {
                        return .failed(.other(server: server))
                    }
                    return .admitted(admission, reach: progress.reach)
                }
            } catch let failure as ServerSyncError where failure.isTransient && lost < Self.patience {
                lost += 1
                do {
                    try await gateway.pause(seconds: Self.retryPause)
                } catch {
                    return await giveUp(ticket, at: address)
                }
            } catch ServerSyncError.refused(let status, _) where status == 404 {
                return .expired(server: server)
            } catch is CancellationError {
                return await giveUp(ticket, at: address)
            }
        }
    }

    private func giveUp(_ ticket: ServerJoinTicket, at address: ServerJoinAddress) async -> Outcome {
        let gateway = gateway
        await Task.detached { await gateway.withdraw(at: address, ticket) }.value
        return .cancelled
    }

    private static func admission(
        _ progress: ServerJoinProgress, ticket: ServerJoinTicket, at address: ServerJoinAddress, server: String
    ) -> ServerAdmission? {
        guard let device = progress.device, let user = progress.user, let incarnation = progress.incarnation else { return nil }
        return ServerAdmission(
            baseURL: address.url, pin: address.pin ?? progress.reach?.pin, serverName: server, token: ticket.secret, device: device,
            user: user, incarnation: incarnation, serverTimeMs: progress.serverTimeMs
        )
    }
}

/// Every address a device may find its server at again, the one in use first, kept so a server that moved between the home
/// network and Tailscale is followed instead of lost.
public struct ServerAddressBook: Sendable, Hashable, Codable {

    public private(set) var addresses: [ServerJoinAddress]

    public init(_ addresses: [ServerJoinAddress]) {
        var seen = Set<String>()
        self.addresses = addresses.filter { seen.insert($0.url.absoluteString).inserted }
    }

    /// The address that was used to join, then whatever else the server said it answers at.
    public init(joined: ServerJoinAddress, others: [ServerJoinAddress], reach: ServerReach?) {
        let told = ([reach?.url].compactMap { $0 } + (reach?.alternates ?? [])).compactMap { URL(string: $0) }
        let pin = joined.pin ?? reach?.pin
        self.init([joined] + others + told.map { ServerJoinAddress(url: $0, pin: pin) })
    }

    /// The addresses to try when `url` stops answering.
    public func others(than url: URL) -> [ServerJoinAddress] {
        addresses.filter { $0.url.absoluteString != url.absoluteString }
    }
}
