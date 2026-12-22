import dnssd
import FlaccyCore
import Foundation
import Network

/// Asks the system for local network access before Flaccy first reaches a server on this Wi-Fi, and tells when the person
/// has said no. The first connection to the local network shows the permission alert and fails while it is up, so the alert
/// is raised ahead of time, while the person is still reading the setup steps, by briefly browsing for Flaccy's Bonjour type
/// (declared in NSBonjourServices).
@MainActor
enum LocalNetworkAccess {

    private static let serviceType = "_flaccy._tcp"
    private static let browseFor: Duration = .seconds(20)
    private nonisolated static let verdictTimeout: Duration = .seconds(2)
    private static var browser: NWBrowser?

    /// Where Local Network is turned on for Flaccy: its own page in Settings, or the list in System Settings on a Mac.
    nonisolated static var settingsURL: URL? {
        #if os(macOS)
        URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_LocalNetwork")
        #else
        URL(string: "app-settings:")
        #endif
    }

    /// Asks once an address names a machine on the network at home, while the person still types the rest of the sign-in. A
    /// server on a tailnet, on this device or out on the internet needs no permission, so no alert comes up for one.
    static func requestIfNeeded(toReach address: String) {
        guard let host = ServerAddress.normalize(address)?.host, LocalNetwork.place(of: host) == .localNetwork else { return }
        requestIfNeeded()
    }

    static func requestIfNeeded() {
        guard browser == nil else { return }
        let started = NWBrowser(for: .bonjour(type: serviceType, domain: nil), using: NWParameters())
        started.stateUpdateHandler = { _ in }
        started.start(queue: .main)
        browser = started
        Task { @MainActor in
            try? await Task.sleep(for: browseFor)
            browser?.cancel()
            browser = nil
        }
    }

    /// Whether this device keeps Flaccy from the machine at `url` because Local Network is off for it: the one cause of
    /// "can't be reached" that looks just like a server that is down. A connection says so while it waits (TN3179).
    nonisolated static func isDenied(toReach url: URL) async -> Bool {
        guard let host = url.host, let port = NWEndpoint.Port(rawValue: UInt16(clamping: url.port ?? (url.scheme == "http" ? 80 : 443)))
        else { return false }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        let verdicts = AsyncStream<Bool> { continuation in
            connection.stateUpdateHandler = { [weak connection] state in
                switch state {
                case .waiting(.dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied))):
                    continuation.yield(true)
                case .waiting:
                    continuation.yield(connection?.currentPath?.unsatisfiedReason == .localNetworkDenied)
                case .ready, .failed, .cancelled:
                    continuation.yield(false)
                default:
                    break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
        }
        let deadline = Task {
            try await Task.sleep(for: verdictTimeout)
            connection.cancel()
        }
        defer {
            deadline.cancel()
            connection.cancel()
        }
        return await verdicts.first { _ in true } ?? false
    }
}
