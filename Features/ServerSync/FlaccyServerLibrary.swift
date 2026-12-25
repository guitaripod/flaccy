import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// The music side of a Flaccy Server: one OpenSubsonic library, signed in with the device token the sync enrolled, so a single
/// row in Servers carries both the songs and the sync.
nonisolated enum FlaccyServerLibrary {

    static let serverType = "flaccy-server"

    /// Adds the server as a remote library, or refreshes the row it already has, and marks it as a Flaccy Server. A server
    /// joined again at another of its addresses keeps its row, so its songs are in the library once and downloads stay.
    @discardableResult
    static func register(_ connection: ServerSetupConnection) async throws -> RemoteServerRecord {
        guard let token = ServerSyncService.deviceToken(for: connection.baseURL) else { throw RemoteFailure.keychain }
        if let former = connection.movedFrom, let known = row(at: former) {
            if row(at: connection.baseURL) == nil {
                try await RemoteServers.shared.relocate(id: known.id, to: connection.baseURL, pin: connection.pin, secret: token)
            } else {
                try await RemoteServers.shared.remove(id: known.id)
            }
        }
        let record = try await RemoteServers.shared.add(
            address: connection.baseURL.absoluteString, name: connection.serverName,
            authentication: .apiKey(token), serverType: serverType, pin: connection.pin
        )
        return record
    }

    /// A server on this device's own loopback address is the library the device itself shares, so its songs are already in the
    /// library and are never added a second time as a remote one.
    static func isThisDevicesOwn(_ url: URL) -> Bool {
        ["127.0.0.1", "localhost", "::1"].contains(url.host(percentEncoded: false)?.lowercased() ?? "")
    }

    /// The row of the Flaccy Server the person added, if any.
    static func record() -> RemoteServerRecord? {
        ServerSyncService.engine.connectedServer.flatMap { row(at: $0.url) }
    }

    /// Every Flaccy Server whose songs are in the library.
    static func rows() -> [RemoteServerRecord] {
        ((try? DatabaseManager.shared.fetchRemoteServers()) ?? []).filter(\.isFlaccyServer)
    }

    private static func row(at url: URL) -> RemoteServerRecord? {
        rows().first { $0.baseURL == url.absoluteString }
    }
}

extension RemoteServerRecord {

    nonisolated var isFlaccyServer: Bool {
        serverType == FlaccyServerLibrary.serverType
    }
}
