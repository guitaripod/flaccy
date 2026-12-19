import FlaccyCore
import Foundation
import MidgarCore

/// The live channel of a Flaccy Server (docs/server/PROTOCOL.md section 9): a WebSocket that tells this device the moment
/// something changed in its scope, so a sync runs now instead of at the next five-minute round.
///
/// Only `poke` frames matter; presence and command frames are logged at debug level and dropped. A poke is a hint to pull,
/// never data, and a connection that opens pulls once itself. The channel reconnects with a jittered backoff that grows to a
/// minute, and stops for good when the server refuses the token, since the engine's own polling reports why. While the channel
/// is down the engine keeps polling, so nothing depends on it.
actor FlaccyServerLiveChannel {

    typealias Backoff = @Sendable (_ attempt: Int) -> Double

    static let pingInterval: Duration = .seconds(30)
    static let openTimeout: Duration = .seconds(15)
    static let pongTimeout: Duration = .seconds(10)
    static let backoff: Backoff = { attempt in
        min(60, pow(2, Double(attempt))) * Double.random(in: 0.75...1.25)
    }

    private let baseURL: URL
    private let trust: ServerKeyTrust
    private let token: @Sendable () -> String?
    private let onPoke: @Sendable () -> Void
    private let backoff: Backoff
    private var runner: Task<Void, Never>?

    init(
        baseURL: URL, trust: ServerKeyTrust = .system, token: @escaping @Sendable () -> String?,
        backoff: @escaping Backoff = FlaccyServerLiveChannel.backoff, onPoke: @escaping @Sendable () -> Void
    ) {
        self.baseURL = baseURL
        self.trust = trust
        self.token = token
        self.backoff = backoff
        self.onPoke = onPoke
    }

    var isRunning: Bool { runner != nil }

    func start() {
        guard runner == nil else { return }
        runner = Task { [weak self] in await self?.run() }
    }

    func stop() {
        runner?.cancel()
        runner = nil
    }

    private func run() async {
        var failures = 0
        while !Task.isCancelled {
            switch await connectOnce() {
            case .refused:
                MidgarLog.notice("The live channel was refused; relying on polling", category: .sync)
                return
            case .opened:
                failures = 0
            case .failed:
                failures += 1
            }
            let pause = backoff(failures)
            MidgarLog.debug("The live channel is down; trying again in \(Int(pause)) s", category: .sync)
            try? await Task.sleep(for: .seconds(pause))
        }
    }

    private enum Outcome {
        case opened
        case failed
        case refused
    }

    private func connectOnce() async -> Outcome {
        guard let token = token() else { return .refused }
        let client = FlaccyServerClient(baseURL: baseURL, token: token, trust: trust)
        guard let socket = try? await client.liveSocket() else { return .failed }
        socket.resume()
        let incoming = Self.incoming(socket)
        defer { socket.cancel(with: .goingAway, reason: nil) }
        guard await Self.answersPing(socket, within: Self.openTimeout) else {
            return Self.isRefusal(socket) ? .refused : .failed
        }
        MidgarLog.info("The live channel is open", category: .sync)
        onPoke()
        return await listen(socket, incoming) ? .opened : .failed
    }

    private func listen(_ socket: URLSessionWebSocketTask, _ incoming: AsyncStream<URLSessionWebSocketTask.Message>) async -> Bool {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [onPoke] in
                for await message in incoming {
                    Self.handle(message, onPoke: onPoke)
                }
            }
            group.addTask {
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.pingInterval)
                    guard !Task.isCancelled, await Self.answersPing(socket, within: Self.pongTimeout) else { return }
                }
            }
            await group.next()
            group.cancelAll()
        }
        return !Task.isCancelled
    }

    /// Reads the socket from the moment it is resumed. URLSession reads nothing, pongs included, unless a receive is waiting, so
    /// a ping sent before the first receive is never answered; and the frames the server replays at once on connecting wait
    /// here until the channel listens.
    private static func incoming(_ socket: URLSessionWebSocketTask) -> AsyncStream<URLSessionWebSocketTask.Message> {
        AsyncStream { continuation in
            let reader = Task {
                while !Task.isCancelled, let message = try? await socket.receive() {
                    continuation.yield(message)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in reader.cancel() }
        }
    }

    /// Whether the server answers a ping within `limit`. A socket that never finishes its handshake, or a connection that died
    /// without closing, gets no answer, and the channel gives up on it instead of waiting forever.
    private static func answersPing(_ socket: URLSessionWebSocketTask, within limit: Duration) async -> Bool {
        let answer = PingAnswer()
        socket.sendPing { error in answer.resolve(error == nil) }
        let timer = Task {
            try? await Task.sleep(for: limit)
            answer.resolve(false)
        }
        defer { timer.cancel() }
        return await withTaskCancellationHandler {
            await answer.value()
        } onCancel: {
            answer.resolve(false)
        }
    }

    private static func isRefusal(_ socket: URLSessionWebSocketTask) -> Bool {
        guard let status = (socket.response as? HTTPURLResponse)?.statusCode else { return false }
        return status == 401 || status == 403
    }

    private struct Frame: Decodable {
        let t: String
        let head: Int64?
    }

    private static func handle(_ message: URLSessionWebSocketTask.Message, onPoke: @Sendable () -> Void) {
        let data: Data
        switch message {
        case .string(let text): data = Data(text.utf8)
        case .data(let bytes): data = bytes
        @unknown default: return
        }
        guard let frame = try? JSONDecoder().decode(Frame.self, from: data) else { return }
        if frame.t == "poke" {
            MidgarLog.info("The live channel poked at change \(frame.head ?? 0)", category: .sync)
            onPoke()
        } else {
            MidgarLog.debug("Ignored a \(frame.t) frame on the live channel", category: .sync)
        }
    }
}

/// The first answer to one ping, whichever comes first: the pong, the timeout, or the wait being cancelled.
private nonisolated final class PingAnswer: @unchecked Sendable {

    private let lock = NSLock()
    private var result: Bool?
    private var waiter: CheckedContinuation<Bool, Never>?

    func resolve(_ answered: Bool) {
        let waiting: CheckedContinuation<Bool, Never>? = lock.withLock {
            guard result == nil else { return nil }
            result = answered
            defer { waiter = nil }
            return waiter
        }
        waiting?.resume(returning: answered)
    }

    func value() async -> Bool {
        await withCheckedContinuation { continuation in
            let known: Bool? = lock.withLock {
                if let result { return result }
                waiter = continuation
                return nil
            }
            if let known { continuation.resume(returning: known) }
        }
    }
}
