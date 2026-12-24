import FlaccyCore
import Foundation
import MidgarCore

/// Sends Play On commands within the server's budget of five a second from one device (docs/server/PROTOCOL.md section 9). A
/// seek or a volume still waiting is replaced by a newer one for the same device, so a scrub or a slider never builds a backlog.
@MainActor
final class PlayOnOutbox {

    typealias Deliver = @MainActor (PlayOn.Command, String) async -> Bool

    private static let budget = 5
    private static let window: Duration = .milliseconds(1_100)

    private struct Letter {
        let to: String
        var command: PlayOn.Command
        let sent: (@MainActor (Bool) -> Void)?
    }

    private let deliver: Deliver
    private var waiting: [Letter] = []
    private var recent: [ContinuousClock.Instant] = []
    private var drain: Task<Void, Never>?

    init(deliver: @escaping Deliver) {
        self.deliver = deliver
    }

    /// Queues `command` for `device`; `sent` hears whether it left this device.
    func send(_ command: PlayOn.Command, to device: String, sent: (@MainActor (Bool) -> Void)? = nil) {
        if Self.supersedes(command), let waitingAt = waiting.lastIndex(where: { $0.to == device && $0.command.name == command.name }) {
            waiting[waitingAt].command = command
        } else {
            waiting.append(Letter(to: device, command: command, sent: sent))
        }
        guard drain == nil else { return }
        drain = Task { [weak self] in await self?.drainWaiting() }
    }

    /// Drops everything not yet sent, for a channel that closed.
    func clear() {
        drain?.cancel()
        drain = nil
        let dropped = waiting
        waiting.removeAll()
        for letter in dropped { letter.sent?(false) }
    }

    private static func supersedes(_ command: PlayOn.Command) -> Bool {
        switch command {
        case .seek, .volume: true
        default: false
        }
    }

    private func drainWaiting() async {
        while !waiting.isEmpty, !Task.isCancelled {
            let now = ContinuousClock.now
            recent.removeAll { now - $0 >= Self.window }
            if recent.count >= Self.budget, let oldest = recent.first {
                try? await Task.sleep(until: oldest + Self.window, clock: .continuous)
                continue
            }
            let letter = waiting.removeFirst()
            recent.append(now)
            let delivered = await deliver(letter.command, letter.to)
            if !delivered {
                MidgarLog.notice("Play On could not send \(letter.command.name)", category: .sync)
            }
            letter.sent?(delivered)
        }
        guard !Task.isCancelled else { return }
        drain = nil
    }
}
