import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore
#if canImport(UIKit)
import UIKit
#endif

/// Play On on this device (docs/server/PROTOCOL.md section 9.1): the person's other devices and what each one plays, this
/// device's own presence, the commands other devices send it, moving the music from one device to another, and the device this
/// one controls. It rides the live channel of the Flaccy Server this device syncs with, so it is there while sync is.
@MainActor
final class PlayOnService {

    static let shared = PlayOnService()
    /// Posted when the devices, the device this one controls, or a move under way change.
    static let didChange = Notification.Name("com.midgarcorp.flaccy.PlayOnDidChange")

    /// A move of the music this device started or asked for, until the music plays where it went.
    struct Move: Equatable {
        let to: String
        let from: String?
    }

    enum NoticeStyle {
        case info
        case success
        case error
    }

    /// How a platform shows what Play On has to say, set by the app at launch.
    var present: (@MainActor (String, NoticeStyle) -> Void)?
    /// Told the level another device has just given this one's player, from 0 to 1.
    var levelWasTurned: (@MainActor (Double) -> Void)?

    private(set) var isOnline = false
    private(set) var target: String?
    private(set) var move: Move?
    /// Whether the last move this device started or asked for put the music where it was meant to go.
    var moveLanded = false
    var roster = PlayOn.Roster()
    var serverDevices: [String: ServerDevice] = [:]
    var held = PlayOnHeld()
    var posted = PlayOnSnapshot()
    var outgoing: PlayOnOutgoing?
    var incoming: [String: PlayOnIncoming] = [:]
    var follow: PlayOnFollow?
    let shelf = PlayOnShelf()
    lazy var outbox = PlayOnOutbox { [weak self] command, device in
        await self?.deliver(command, to: device) ?? false
    }
    lazy var publisher = PlayOnPresencePublisher()
    var ticker: Task<Void, Never>?
    var seekDebounce: Task<Void, Never>?
    var pendingVolume: Double?
    var volumeSend: Task<Void, Never>?
    private var channel: FlaccyServerLiveChannel?
    private var events: Task<Void, Never>?
    private var lostTouch: Task<Void, Never>?
    private var remembered: String?
    var offers = PlayOn.Offer()
    private var onlineSince: ContinuousClock.Instant?
    private var namesAskedAt: ContinuousClock.Instant?
    private var namesAskedFor: Set<String> = []
    #if os(iOS)
    private var backgroundGrace: UIBackgroundTaskIdentifier = .invalid
    private var graceEnds: Task<Void, Never>?
    private var graceUntil: ContinuousClock.Instant = .now
    #endif

    private init() {
        shelf.onFound = { [weak self] in
            self?.announce()
            self?.remoteDidChange()
        }
    }

    /// Starts listening to this device's own player, once at launch.
    func launched() {
        publisher.start()
        remembered = PlayOnMemory.device
    }

    /// True while this device controls another, or did when iOS ended the app a moment ago and will again once that device
    /// answers.
    var controlsAnother: Bool { target != nil || remembered != nil }

    /// Takes control again of the device this one controlled when the app was ended, unless the person has started something
    /// else since.
    private func resumeControl(of presence: PlayOn.Presence) {
        guard remembered == presence.device else { return }
        remembered = nil
        guard target == nil, move == nil, localState != .playing, presence.state == .playing || presence.state == .paused else { return }
        MidgarLog.info("Play On goes on controlling \(name(of: presence.device)) after a new launch", category: .sync)
        setTarget(presence.device)
    }

    /// The sink the next live channel delivers its events to, kept in order on the main actor.
    func channelEvents() -> @Sendable (FlaccyServerLiveChannel.Event) -> Void {
        let (stream, continuation) = AsyncStream.makeStream(of: FlaccyServerLiveChannel.Event.self)
        events?.cancel()
        events = Task { [weak self] in
            for await event in stream {
                self?.handle(event)
            }
        }
        return { continuation.yield($0) }
    }

    func attach(_ channel: FlaccyServerLiveChannel) {
        self.channel = channel
    }

    /// The channel was let go on purpose, such as an iPhone going to the background with nothing playing. The device this one
    /// controls stays the one it controls until the channel opens again, unless the server itself is gone.
    func detach() {
        channel = nil
        events?.cancel()
        events = nil
        wentOffline(onPurpose: true)
        if ServerSyncService.engine.connectedServer == nil { setTarget(nil) }
    }

    private func handle(_ event: FlaccyServerLiveChannel.Event) {
        switch event {
        case .opened: cameOnline()
        case .closed: wentOffline()
        case .frame(let frame): take(frame)
        }
    }

    private func cameOnline() {
        isOnline = true
        onlineSince = .now
        lostTouch?.cancel()
        lostTouch = nil
        MidgarLog.info("Play On is online", category: .sync)
        publisher.publish(force: true)
        loadDeviceNames(force: true)
        if let target { outbox.send(.refresh, to: target) }
        announce()
    }

    private func wentOffline(onPurpose: Bool = false) {
        guard isOnline || !roster.isEmpty else { return }
        isOnline = false
        onlineSince = nil
        if onPurpose, let target { roster.keep(only: target) } else { roster.clear() }
        outbox.clear()
        publisher.forget()
        if !onPurpose { remembered = nil }
        MidgarLog.info("Play On is offline", category: .sync)
        if !onPurpose, let target { loseTouchLater(with: target) }
        if let outgoing { finish(outgoing, refusal: .noAnswer) }
        announce()
        remoteDidChange()
    }

    /// Gives a channel that dropped a little time to come back before the device it controlled is let go.
    private func loseTouchLater(with device: String) {
        lostTouch?.cancel()
        let name = name(of: device)
        lostTouch = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard let self, !Task.isCancelled, !self.isOnline, self.target == device else { return }
            self.setTarget(nil)
            self.notify(String(localized: "Lost touch with \(name). This device plays its own music again."), .error)
        }
    }

    /// Sends one command. A press that comes while the channel is on its way back, as when the app has just been opened
    /// again, waits a moment for it.
    func deliver(_ command: PlayOn.Command, to device: String) async -> Bool {
        #if DEBUG && (targetEnvironment(simulator) || os(macOS))
        if stagedSelfID != nil {
            PlayOnStage.obey(command, by: device)
            return true
        }
        #endif
        if !isOnline { await waitForChannel(within: .seconds(4)) }
        guard isOnline, let channel else { return false }
        return await channel.send(command.frame(to: device))
    }

    func sendPresence(_ frame: PlayOnJSON) async -> Bool {
        guard isOnline, let channel else { return false }
        return await channel.send(frame)
    }

    private func take(_ frame: PlayOnJSON) {
        switch frame["t"].string {
        case "presence":
            guard let presence = PlayOn.Presence(frame: frame), presence.device != selfID else { return }
            arrived(presence)
        case "command":
            guard let received = PlayOn.Received(frame: frame), received.from != selfID else { return }
            run(received)
        case "error":
            refused(code: frame["code"].string ?? "", message: frame["message"].string ?? "")
        default:
            _ = ServerJoinRequests.shared.take(frame)
        }
    }

    private func arrived(_ presence: PlayOn.Presence) {
        let knownName = name(of: presence.device)
        guard roster.apply(presence, receivedMs: Self.nowMs) else { return }
        if serverDevices[presence.device] == nil { loadDeviceNames(for: presence.device) }
        if presence.device == target {
            held.settle(presence)
            if presence.state == .offline { targetWentAway(named: knownName) }
        }
        offers.settle(roster.ordered)
        followIfLanded(presence)
        resumeControl(of: presence)
        announce()
        if presence.device == target { remoteDidChange() }
    }

    private func targetWentAway(named name: String) {
        setTarget(nil)
        notify(String(localized: "\(name) went offline. This device plays its own music again."), .info)
    }

    private func refused(code: String, message: String) {
        MidgarLog.notice("The live channel refused a Play On frame: \(code) \(message)", category: .sync)
        guard code == "target_offline" else { return }
        if let outgoing {
            finish(outgoing, refusal: .offline)
        } else if let follow {
            give(up: follow)
        } else if let target {
            targetWentAway(named: name(of: target))
        }
    }

    /// Reads the names the server keeps for a device this one has not seen named, once for each device.
    private func loadDeviceNames(for device: String) {
        guard !namesAskedFor.contains(device) else { return }
        namesAskedFor.insert(device)
        loadDeviceNames(force: true)
    }

    private func loadDeviceNames(force: Bool) {
        if !force, let asked = namesAskedAt, ContinuousClock.now - asked < .seconds(30) { return }
        namesAskedAt = .now
        Task { [weak self] in
            guard let devices = try? await ServerSyncService.engine.devices() else { return }
            self?.serverDevices = Dictionary(devices.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            self?.publisher.publish(force: false)
            self?.announce()
        }
    }

    #if DEBUG
    /// The id this device goes by in a household `PlayOnStage` posed for a capture, nil otherwise.
    private(set) var stagedSelfID: String?
    #endif

    var selfID: String? {
        #if DEBUG
        if let stagedSelfID { return stagedSelfID }
        #endif
        return ServerSyncService.engine.connectedServer?.deviceID
    }

    /// The name of the Flaccy Server Play On rides, nil while this device has none, which hides Play On.
    var serverName: String? {
        #if DEBUG
        if stagedSelfID != nil { return "Flaccy Server" }
        #endif
        return ServerSyncService.engine.connectedServer?.name
    }

    /// True while this device can see and reach its others.
    var isAvailable: Bool { isOnline && selfID != nil }

    /// The person's other devices that are online, playing first.
    var otherDevices: [PlayOn.Device] {
        roster.ordered.filter { $0.id != selfID && $0.state != .offline }
    }

    /// True when `device` has music that can be brought here in one press.
    func canPlayHere(from device: String) -> Bool {
        let state = roster[device]?.state ?? .idle
        return move == nil && isOnline && (state == .playing || state == .paused)
    }

    var ownName: String {
        selfID.flatMap { serverDevices[$0]?.name } ?? ServerSyncService.deviceName
    }

    func name(of device: String) -> String {
        if let named = roster[device]?.name, !named.isEmpty { return named }
        if let listed = serverDevices[device]?.name, !listed.isEmpty { return listed }
        return String(localized: "Another Device")
    }

    func kind(of device: String) -> PlayOn.Kind {
        if let kind = roster[device]?.now?.kind { return kind }
        switch serverDevices[device]?.platform {
        case "macos": return .mac
        case "linux": return .linux
        case "ios": return .iphone
        case "tvos": return .tv
        default: return .other
        }
    }

    static var ownKind: PlayOn.Kind {
        #if os(macOS)
        .mac
        #elseif os(tvOS)
        .tv
        #else
        DeviceKind.isPad ? .ipad : .iphone
        #endif
    }

    var localState: PlayOn.State {
        let engine = AudioPlayer.local.engine
        if engine.isPlaying { return .playing }
        return engine.currentTrack == nil ? .idle : .paused
    }

    /// What a device is doing now, as a list says it: its song and artist, or that it is quiet.
    func summary(of device: PlayOn.Device) -> String {
        guard let song = device.song, device.state != .idle else { return String(localized: "Not playing") }
        let line = song.artist.isEmpty ? song.title : [song.title, song.artist].joinedByDots()
        return device.state == .paused ? String(localized: "Paused: \(line)") : line
    }

    /// What a list of the person's devices offers now.
    var board: PlayOn.Board {
        PlayOn.Board(devices: otherDevices, own: localState, target: target)
    }

    /// Sends the music in hand to `device`, nil for this one, whatever plays there. With no music in hand the device is
    /// controlled, and what the person picks next starts there.
    func send(to device: String?) {
        guard move == nil, target != device else { return }
        switch (board.lead, target, device) {
        case (.start, _, _): setTarget(device)
        case (.send, let target?, _): askToMove(from: target, to: device ?? selfID ?? "")
        case (.send, nil, let device?): sendMusic(to: device)
        case (.send, nil, nil): return
        }
        AudioPlayer.local.playFeedback(.selection)
    }

    /// Takes control of `device` as it is, leaving its music and this device's alone.
    func control(_ device: String?) {
        guard move == nil else { return }
        setTarget(device)
        AudioPlayer.local.playFeedback(.selection)
    }

    /// Asks `device` to move its music to this one.
    func bringHere(from device: String) {
        guard move == nil, let selfID else { return }
        askToMove(from: device, to: selfID)
        AudioPlayer.local.playFeedback(.selection)
    }

    func setTarget(_ device: String?) {
        guard target != device else { return }
        remembered = nil
        PlayOnMemory.device = device
        if let old = target { MidgarLog.info("Play On let go of \(name(of: old))", category: .sync) }
        target = device
        held = PlayOnHeld()
        lostTouch?.cancel()
        lostTouch = nil
        seekDebounce?.cancel()
        if let device {
            MidgarLog.info("Play On controls \(name(of: device))", category: .sync)
            outbox.send(.refresh, to: device)
        }
        announce()
        remoteDidChange(force: true)
    }

    func announce() {
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    func notify(_ message: String, _ style: NoticeStyle) {
        MidgarLog.info("Play On says: \(message)", category: .sync)
        present?(message, style)
    }

    #if DEBUG
    /// Poses `presences` as the household this device sees, controlling `controlling`, with no server behind them.
    func stage(_ presences: [PlayOn.Presence], controlling: String?, as selfID: String) {
        stagedSelfID = selfID
        isOnline = true
        onlineSince = .now
        offers = PlayOn.Offer()
        roster.clear()
        for presence in presences {
            _ = roster.apply(presence, receivedMs: Self.nowMs)
        }
        shelf.look(for: presences.compactMap(\.song) + presences.flatMap { $0.now?.next ?? [] })
        target = controlling
        announce()
        remoteDidChange(force: true)
    }

    /// Hears one posed device say something new.
    func pose(_ presence: PlayOn.Presence) {
        arrived(presence)
    }
    #endif

    func beginMove(_ move: Move?) {
        if move != nil { moveLanded = false }
        self.move = move
        announce()
    }

    static var nowMs: Int64 {
        Int64((Date().timeIntervalSince1970 * 1000).rounded())
    }

    var serverNowMs: Int64 {
        roster.clock.serverNow(localMs: Self.nowMs)
    }

    /// True while this device should keep its channel open with the app in the background: always on a Mac, on an Apple TV
    /// while it plays, and on an iPhone or iPad while it plays and for a little while after, so a pause from another device
    /// can be undone.
    var keepsChannelInBackground: Bool {
        #if os(macOS)
        true
        #elseif os(tvOS)
        AudioPlayer.local.engine.isPlaying
        #else
        AudioPlayer.local.engine.isPlaying || backgroundGrace != .invalid
        #endif
    }

    /// This device started or stopped playing.
    func localPlaybackChanged() {
        if AudioPlayer.local.engine.isPlaying, target != nil, outgoing == nil {
            MidgarLog.info("This device started playing, so Play On stops controlling another", category: .sync)
            setTarget(nil)
        }
        #if os(iOS)
        holdChannelAfterPlayback()
        #endif
        ServerSyncLifecycle.shared.playOnNeedsChanged()
    }

    private static let backgroundGraceLength: Duration = .seconds(25)

    /// Opens the channel for someone who works the devices without the app in front of them (Siri, a control, a widget, the
    /// watch, Handoff) and waits until the devices have said what they play. The channel stays open for a while after, so
    /// what was asked is carried out and the next press finds it open. False when the server cannot be reached in time.
    func reachDevices(within timeout: Duration = .seconds(8)) async -> Bool {
        #if os(iOS)
        if UIApplication.shared.applicationState != .active { holdChannel(for: Self.backgroundGraceLength) }
        #endif
        ServerSyncLifecycle.shared.playOnNeedsChanged()
        let deadline = ContinuousClock.now + timeout
        while !hasHeardDevices, ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }
        return isAvailable
    }

    /// True once the devices online have had time to say what they play: the server passes their last words on as soon as the
    /// channel opens, all of them together.
    private var hasHeardDevices: Bool {
        guard isAvailable, let onlineSince else { return false }
        let open = ContinuousClock.now - onlineSince
        return open > .milliseconds(1_500) || (open > .milliseconds(300) && !otherDevices.isEmpty)
    }

    private func waitForChannel(within timeout: Duration) async {
        let deadline = ContinuousClock.now + timeout
        while !isOnline, ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Waits until a move this device started or asked for has ended; true when the music went where it was meant to go.
    @discardableResult
    func waitForMove(within timeout: Duration = .seconds(14)) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while move != nil, ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }
        return move == nil && moveLanded
    }

    #if os(iOS)
    /// Keeps the app awake for a short while after the music stops in the background, so the pause another device sent can be
    /// followed by its play; iOS suspends the app after that, and the device leaves the others' lists.
    private func holdChannelAfterPlayback() {
        let playing = AudioPlayer.local.engine.isPlaying
        let background = UIApplication.shared.applicationState == .background
        if playing || !background {
            endGrace()
            return
        }
        guard backgroundGrace == .invalid, isOnline else { return }
        holdChannel(for: Self.backgroundGraceLength)
    }

    /// Keeps the app awake and its channel open for `length` more with the app in the background.
    private func holdChannel(for length: Duration) {
        graceUntil = max(graceUntil, .now + length)
        guard backgroundGrace == .invalid else { return }
        backgroundGrace = UIApplication.shared.beginBackgroundTask(withName: "Play On") { [weak self] in
            MainActor.assumeIsolated { self?.endGrace() }
        }
        graceEnds = Task { [weak self] in
            while let until = self?.graceUntil, ContinuousClock.now < until {
                try? await Task.sleep(until: until, clock: .continuous)
                guard !Task.isCancelled else { return }
            }
            self?.endGrace()
        }
    }

    private func endGrace() {
        graceEnds?.cancel()
        graceEnds = nil
        graceUntil = .now
        guard backgroundGrace != .invalid else { return }
        let task = backgroundGrace
        backgroundGrace = .invalid
        ServerSyncLifecycle.shared.playOnNeedsChanged()
        UIApplication.shared.endBackgroundTask(task)
    }
    #endif
}
