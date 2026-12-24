import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// A WatchConnectivity reply on its way to the main actor. The session waits for the one call and may be answered from any queue.
nonisolated struct WatchReply: @unchecked Sendable {
    let send: ([String: Any]) -> Void
}

/// Answers the watch's remote for the person's devices (`WristRemote`): the watch has no channel to the Flaccy Server, so this
/// iPhone, awake for it even in a pocket, says what every device plays and carries out what the wrist asks.
@MainActor
enum WatchPlayOnBridge {

    private static var service: PlayOnService { .shared }
    private static let answerWait: Duration = .milliseconds(900)
    private static var hasRestoredQueue = false

    /// True while the watch has something to control: a Flaccy Server this iPhone syncs with.
    static var isOffered: Bool {
        service.serverName != nil && PurchaseManager.shared.includesServerSync
    }

    static func answer(_ message: [String: Any]) async -> [String: Any] {
        guard let request = WristRemote.decode(WristRemote.Request.self, from: message[SyncKeys.wristRemote]) else { return [:] }
        let state = await carryOut(request)
        return WristRemote.encode(state).map { [SyncKeys.wristRemote: $0] } ?? [:]
    }

    private static func carryOut(_ request: WristRemote.Request) async -> WristRemote.State {
        do {
            try await PlayOnRemote.reach()
            await restoreQueueOnce()
            if request.action != .look, let device = request.device {
                MidgarLog.info("The watch asks \(service.name(of: device)) to \(request.action)", category: .sync)
                try await perform(request.action, on: device)
            }
            return WristRemote.State(devices: devices)
        } catch {
            return WristRemote.State(devices: devices, problem: problem(for: error))
        }
    }

    /// Puts back the queue this iPhone last played, so the wrist can go on with it after iOS ended the app.
    private static func restoreQueueOnce() async {
        guard !hasRestoredQueue else { return }
        hasRestoredQueue = true
        await IntentLibrary.restoreSavedQueue()
    }

    private static func perform(_ action: WristRemote.Action, on device: String) async throws {
        if case .move(let destination) = action { return try await PlayOnRemote.move(from: device, to: destination) }
        guard let command = command(for: action) else { return }
        guard device != service.selfID else { return service.workOwnPlayer(command) }
        try PlayOnRemote.requireMusic(on: device)
        let before = service.roster[device]?.at
        if service.target == device { service.hold(command) }
        service.outbox.send(command, to: device)
        await waitForWord(of: device, after: before)
    }

    private static func command(for action: WristRemote.Action) -> PlayOn.Command? {
        switch action {
        case .look, .move: nil
        case .play: .play
        case .pause: .pause
        case .next: .next
        case .previous: .previous
        case .seek(let ms): .seek(ms: ms)
        case .volume(let level): .volume(level)
        }
    }

    /// Waits a moment for the device to say what it does now, so the answer to the wrist already shows it.
    private static func waitForWord(of device: String, after before: Int64?) async {
        let deadline = ContinuousClock.now + answerWait
        while service.roster[device]?.at == before, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(40))
        }
    }

    private static var devices: [WristRemote.Device] {
        let serverNow = service.serverNowMs
        let others = service.otherDevices.map { device in
            WristRemote.Device(
                id: device.id, name: service.name(of: device.id), kind: service.kind(of: device.id),
                hasMusic: device.song != nil && device.state != .idle, isPlaying: device.state == .playing,
                title: device.song?.title ?? "", artist: device.song?.artist ?? "",
                positionMs: device.position(atServer: serverNow), durationMs: device.durationMs, volume: device.now?.volume
            )
        }
        return (ownDevice.map { [$0] } ?? []) + others
    }

    private static var ownDevice: WristRemote.Device? {
        guard let id = service.selfID else { return nil }
        let engine = AudioPlayer.local.engine
        let track = engine.currentTrack
        let milliseconds = { (seconds: TimeInterval) in seconds.isFinite ? Int64(max(seconds, 0) * 1000) : 0 }
        return WristRemote.Device(
            id: id, name: service.ownName, kind: PlayOnService.ownKind, isPhone: true, hasMusic: track != nil,
            isPlaying: engine.isPlaying, title: track?.title ?? "", artist: track?.artist ?? "",
            positionMs: milliseconds(engine.currentTime), durationMs: milliseconds(engine.duration)
        )
    }

    private static func problem(for error: Error) -> WristRemote.Problem {
        switch error as? FlaccyIntentError {
        case .noServer: .noServer
        case .playOnNeedsPro: .needsPro
        case .trialEnded: .trialEnded
        case .serverUnreachable: .serverUnreachable
        case .deviceOffline, .nothingElsewhere: .deviceOffline
        case .didNotMove: .didNotMove
        default: .failed
        }
    }
}
