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

    private(set) var isOnline = false
    private(set) var target: String?
    private(set) var move: Move?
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
    private var namesAskedAt: ContinuousClock.Instant?
    private var namesAskedFor: Set<String> = []
    #if os(iOS)
    private var backgroundGrace: UIBackgroundTaskIdentifier = .invalid
    private var graceEnds: Task<Void, Never>?
    #endif

    private init() {
        shelf.onFound = { [weak self] in self?.remoteDidChange() }
    }

    /// Starts listening to this device's own player, once at launch.
    func launched() {
        publisher.start()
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

    /// The channel was let go on purpose, such as an iPhone going to the background with nothing playing.
    func detach() {
        channel = nil
        events?.cancel()
        events = nil
        wentOffline()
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
        lostTouch?.cancel()
        lostTouch = nil
        MidgarLog.info("Play On is online", category: .sync)
        publisher.publish(force: true)
        loadDeviceNames(force: true)
        if let target { outbox.send(.refresh, to: target) }
        announce()
    }

    private func wentOffline() {
        guard isOnline || !roster.isEmpty else { return }
        isOnline = false
        roster.clear()
        outbox.clear()
        publisher.forget()
        MidgarLog.info("Play On is offline", category: .sync)
        if let target { loseTouchLater(with: target) }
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

    func deliver(_ command: PlayOn.Command, to device: String) async -> Bool {
        guard let channel else { return false }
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
            break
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
        followIfLanded(presence)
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
        default: return .other
        }
    }

    static var ownKind: PlayOn.Kind {
        #if os(macOS)
        .mac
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


    /// What choosing `device` (nil for this one) would do, for the list to say so before the person taps.
    func choice(for device: String?) -> PlayOn.Choice {
        let drivenState = target.map { roster[$0]?.state ?? .offline } ?? localState
        let chosenState = device.map { roster[$0]?.state ?? .offline } ?? localState
        return PlayOn.Choice.of(driven: drivenState, chosen: chosenState, sameDevice: target == device)
    }

    /// The person chose `device` in a list, nil for this one: the music moves there or the person takes control of it.
    func choose(_ device: String?) {
        guard move == nil else { return }
        switch choice(for: device) {
        case .stay:
            return
        case .control:
            setTarget(device)
        case .move:
            if let target {
                askToMove(from: target, to: device ?? selfID ?? "")
            } else if let device {
                sendMusic(to: device)
            }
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
        roster.clear()
        for presence in presences {
            _ = roster.apply(presence, receivedMs: Self.nowMs)
        }
        shelf.look(for: presences.compactMap(\.song) + presences.flatMap { $0.now?.next ?? [] })
        target = controlling
        announce()
        remoteDidChange(force: true)
    }
    #endif

    func beginMove(_ move: Move?) {
        self.move = move
        announce()
    }

    static var nowMs: Int64 {
        Int64((Date().timeIntervalSince1970 * 1000).rounded())
    }

    var serverNowMs: Int64 {
        roster.clock.serverNow(localMs: Self.nowMs)
    }


    /// True while this device should keep its channel open with the app in the background: always on a Mac, and on an iPhone
    /// or iPad while it plays, and for a little while after, so a pause from another device can be undone.
    var keepsChannelInBackground: Bool {
        #if os(macOS)
        true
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

    #if os(iOS)
    private static let backgroundGraceLength: Duration = .seconds(25)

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
        backgroundGrace = UIApplication.shared.beginBackgroundTask(withName: "Play On") { [weak self] in
            MainActor.assumeIsolated { self?.endGrace() }
        }
        graceEnds = Task { [weak self] in
            try? await Task.sleep(for: Self.backgroundGraceLength)
            guard !Task.isCancelled else { return }
            self?.endGrace()
        }
    }

    private func endGrace() {
        graceEnds?.cancel()
        graceEnds = nil
        guard backgroundGrace != .invalid else { return }
        let task = backgroundGrace
        backgroundGrace = .invalid
        ServerSyncLifecycle.shared.playOnNeedsChanged()
        UIApplication.shared.endBackgroundTask(task)
    }
    #endif
}
