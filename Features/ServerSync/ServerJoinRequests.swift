import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// The devices that ask to join this person's Flaccy Server, such as a new Apple TV, as the server tells them over the live
/// channel, and the answers to them. A screen that can show a question sets `onQuestion`; the same device is asked about once,
/// however often the server repeats the list.
@MainActor
final class ServerJoinRequests {

    static let shared = ServerJoinRequests()

    /// Shows the question for a device, or takes it off the screen when nobody waits any more.
    var onQuestion: ((ServerWaitingDevice?) -> Void)? {
        didSet { show() }
    }

    private(set) var waiting: [ServerWaitingDevice] = []
    private var answered: Set<String> = []
    private var shown: String?

    /// Takes a live channel frame; false when it is no list of waiting devices.
    func take(_ frame: PlayOnJSON) -> Bool {
        guard let devices = ServerWaitingDevice.waiting(in: frame) else { return false }
        update(devices)
        return true
    }

    /// Asks the server once, for a device whose live channel is closed.
    func refresh() async {
        guard let server = ServerSyncService.engine.connectedServer, let client = Self.client(for: server),
              let devices = try? await client.waitingDevices()
        else { return }
        update(devices)
    }

    /// Lets the device in, or turns it away. Throws what the server or the network answered.
    func answer(_ device: ServerWaitingDevice, allow: Bool) async throws {
        guard let server = ServerSyncService.engine.connectedServer, let client = Self.client(for: server) else {
            throw ServerSyncError.notConnected
        }
        try await client.answerWaitingDevice(id: device.id, allow: allow)
        MidgarLog.info("A device asking to join was \(allow ? "allowed" : "turned away")", category: .sync)
        answered.insert(device.id)
        waiting.removeAll { $0.id == device.id }
        settle(device)
    }

    /// The person put the question away without answering: it is not asked again for this device.
    func dismiss(_ device: ServerWaitingDevice) {
        answered.insert(device.id)
        settle(device)
    }

    private func settle(_ device: ServerWaitingDevice) {
        if shown == device.id { shown = nil }
        show()
    }

    private func update(_ devices: [ServerWaitingDevice]) {
        guard devices != waiting else { return }
        waiting = devices
        show()
    }

    private func show() {
        guard let onQuestion else { return }
        let next = waiting.first { !answered.contains($0.id) }
        guard next?.id != shown else { return }
        shown = next?.id
        onQuestion(next)
    }

    private static func client(for server: ServerSyncServer) -> FlaccyServerClient? {
        ServerSyncService.deviceToken(for: server.url).map {
            FlaccyServerClient(baseURL: server.url, token: $0, trust: server.trust)
        }
    }
}

/// The words of the question, the same on iPhone, iPad and Mac.
enum ServerJoinCopy {

    static func title(_ device: ServerWaitingDevice) -> String {
        String(localized: "Let \(device.name) in?")
    }

    static func body(_ device: ServerWaitingDevice, server: String) -> String {
        String(localized: "It wants to play your music from \(server) and share your playlists and plays. Allow it only if it shows \(device.code) on its screen.")
    }

    static var allow: String { String(localized: "Allow") }
    static var deny: String { String(localized: "Don\u{2019}t Allow") }

    static func allowed(_ device: ServerWaitingDevice) -> String {
        String(localized: "\(device.name) can play your music now")
    }

    static var failed: String {
        String(localized: "That didn\u{2019}t work. The device may have stopped waiting, or the server is out of reach. Ask again on the new device.")
    }
}
