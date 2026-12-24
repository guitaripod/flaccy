import FlaccyCore
import Foundation
import MidgarCore
import Observation
import os
import WatchConnectivity
import WatchKit

/// The person's other devices as the wrist sees them. Every look and every press goes through the iPhone, which holds the
/// channel to the Flaccy Server; a press shows at once and is settled by the iPhone's answer.
@MainActor
@Observable
final class WatchDeviceRemote {

    static let shared = WatchDeviceRemote()

    private(set) var state: WristRemote.State?
    private(set) var isPhoneAway = false
    /// Where the music is moving to, while it moves.
    private(set) var destination: String?
    private(set) var problem: WristRemote.Problem?

    @ObservationIgnored private var heardAt = ContinuousClock.now
    @ObservationIgnored private var pressCount = 0
    @ObservationIgnored private var volumeSend: Task<Void, Never>?
    @ObservationIgnored private var isPosed = false

    private static let lookInterval: Duration = .seconds(3)
    private static let volumePause: Duration = .milliseconds(180)

    /// Keeps the devices up to date for as long as the screen that shows them stays open.
    func follow() async {
        while !Task.isCancelled {
            await look()
            try? await Task.sleep(for: Self.lookInterval)
        }
    }

    func position(of device: WristRemote.Device, at now: ContinuousClock.Instant = .now) -> TimeInterval {
        TimeInterval(device.position(after: Int64((now - heardAt) / .milliseconds(1)))) / 1000
    }

    func press(_ action: WristRemote.Action, on device: WristRemote.Device) {
        WKInterfaceDevice.current().play(.click)
        expect(action, of: device)
        Task { await send(action, to: device.id) }
    }

    /// Follows the crown at once and sends the level when it rests, so one turn is one command and not fifty.
    func setVolume(_ level: Double, of device: WristRemote.Device) {
        expect(.volume(level), of: device)
        volumeSend?.cancel()
        volumeSend = Task {
            try? await Task.sleep(for: Self.volumePause)
            guard !Task.isCancelled else { return }
            await send(.volume(level), to: device.id)
        }
    }

    /// Moves the music of `source` to `destination`; true when it plays there.
    func move(from source: String, to destination: String) async -> Bool {
        guard self.destination == nil else { return false }
        WKInterfaceDevice.current().play(.start)
        self.destination = destination
        await send(.move(to: destination), to: source)
        self.destination = nil
        let landed = problem == nil && !isPhoneAway
        WKInterfaceDevice.current().play(landed ? .success : .failure)
        return landed
    }

    private func look() async {
        guard destination == nil else { return }
        let asked = pressCount
        let answer = await ask(WristRemote.Request(.look))
        guard asked == pressCount else { return }
        if let answer, answer.problem == nil { problem = nil }
        take(answer)
    }

    private func send(_ action: WristRemote.Action, to device: String) async {
        pressCount += 1
        let press = pressCount
        problem = nil
        let answer = await ask(WristRemote.Request(action, device: device))
        guard press == pressCount else { return }
        take(answer)
    }

    /// Shows the press before the iPhone answers, going on from where the song is by now.
    private func expect(_ action: WristRemote.Action, of device: WristRemote.Device) {
        pressCount += 1
        guard var settled = state else { return }
        let elapsed = Int64((ContinuousClock.now - heardAt) / .milliseconds(1))
        for index in settled.devices.indices {
            settled.devices[index].positionMs = settled.devices[index].position(after: elapsed)
        }
        heardAt = .now
        state = settled.expecting(action, of: device.id)
    }

    private func take(_ answer: WristRemote.State?) {
        guard !isPosed else { return }
        guard let answer else {
            isPhoneAway = true
            return
        }
        isPhoneAway = false
        if let failure = answer.problem {
            if problem != failure { WKInterfaceDevice.current().play(.failure) }
            problem = failure
        }
        guard !(answer.devices.isEmpty && answer.problem != nil && state != nil) else { return }
        state = answer
        heardAt = .now
    }

    /// Asks the iPhone, waking Flaccy there when it is not running; nil when the iPhone is out of reach.
    private func ask(_ request: WristRemote.Request) async -> WristRemote.State? {
        let session = WCSession.default
        guard !isPosed, session.activationState == .activated, session.isReachable, let payload = WristRemote.encode(request)
        else { return nil }
        return await withCheckedContinuation { continuation in
            let isAnswered = OSAllocatedUnfairLock(initialState: false)
            let finish: @Sendable (WristRemote.State?) -> Void = { state in
                let isFirst = isAnswered.withLock { answered in
                    defer { answered = true }
                    return !answered
                }
                if isFirst { continuation.resume(returning: state) }
            }
            session.sendMessage([SyncKeys.wristRemote: payload], replyHandler: { @Sendable reply in
                finish(WristRemote.decode(WristRemote.State.self, from: reply[SyncKeys.wristRemote]))
            }, errorHandler: { @Sendable error in
                MidgarLog.notice("The iPhone did not answer the remote: \(error.localizedDescription)", category: .connectivity)
                finish(nil)
            })
        }
    }

    #if targetEnvironment(simulator)
    /// Poses a household for a picture, with no iPhone behind it.
    func pose(away: Bool) {
        isPosed = true
        isPhoneAway = away
        heardAt = .now
        state = away ? nil : WristRemote.State(devices: [
            WristRemote.Device(id: "phone", name: "iPhone", kind: .iphone, isPhone: true),
            WristRemote.Device(
                id: "mac", name: "MacBook Pro", kind: .mac, hasMusic: true, isPlaying: true, title: "Glass Harbour",
                artist: "Northern Arcade", positionMs: 74_000, durationMs: 243_000, volume: 0.6
            ),
            WristRemote.Device(
                id: "linux", name: "Studio", kind: .linux, hasMusic: true, title: "Paper Lanterns", artist: "Velvet Meridian",
                positionMs: 20_000, durationMs: 201_000, volume: 0.4
            ),
        ])
    }
    #endif
}
