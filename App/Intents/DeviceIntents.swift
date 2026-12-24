#if !LEGACY_MAC_HANDOFF
import AppIntents
import FlaccyCore
import Foundation

/// One of the person's other devices as Shortcuts and Siri name it, keyed by the id their Flaccy Server gave it.
nonisolated struct PlayOnDeviceEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Device")
    static let defaultQuery = PlayOnDeviceQuery()

    let id: String
    let name: String
    let symbol: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: symbol))
    }

    @MainActor
    init(id: String) {
        let service = PlayOnService.shared
        self.id = id
        name = service.name(of: id)
        symbol = PlayOnCopy.symbol(for: service.kind(of: id))
    }
}

nonisolated struct PlayOnDeviceQuery: EntityStringQuery {

    /// A device a shortcut was saved with keeps its place in it while it is offline; running the shortcut then says so.
    @MainActor
    func entities(for identifiers: [String]) async throws -> [PlayOnDeviceEntity] {
        _ = await PlayOnService.shared.reachDevices()
        return identifiers.map(PlayOnDeviceEntity.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [PlayOnDeviceEntity] {
        let query = LibrarySearch.Query(string)
        return LibrarySearch.bestFirst(try await suggestedEntities()) { query.rank(name: $0.name) }
    }

    @MainActor
    func suggestedEntities() async throws -> [PlayOnDeviceEntity] {
        _ = await PlayOnService.shared.reachDevices()
        return PlayOnService.shared.otherDevices.map { PlayOnDeviceEntity(id: $0.id) }
    }
}

/// What a shortcut does to the music on another device without taking control of it.
nonisolated enum DeviceAction: String, AppEnum {
    case playPause
    case play
    case pause
    case next
    case previous

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Action")
    static let caseDisplayRepresentations: [DeviceAction: DisplayRepresentation] = [
        .playPause: "Play or Pause", .play: "Play", .pause: "Pause", .next: "Next Song", .previous: "Previous Song",
    ]
}

/// Brings the music another device plays to this one.
struct PlayHereIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Here"
    static let description = IntentDescription("Brings the music on another device to this one, at the same place in the song.")

    @Parameter(title: "Device")
    var device: PlayOnDeviceEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Play here from \(\.$device)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await PlayOnRemote.playHere(from: device?.id)
        return .result()
    }
}

/// Moves the music, from this device or whichever plays it, to the device chosen.
struct PlayOnDeviceIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play on Device"
    static let description = IntentDescription("Moves your music to another device, at the same place in the song.")

    @Parameter(title: "Device")
    var device: PlayOnDeviceEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Play on \(\.$device)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await PlayOnRemote.move(to: device.id)
        return .result()
    }
}

/// Plays, pauses or skips on another device.
struct ControlDeviceIntent: AppIntent {
    static let title: LocalizedStringResource = "Control Device"
    static let description = IntentDescription("Plays, pauses or skips the music on another device.")

    @Parameter(title: "Action", default: .playPause)
    var action: DeviceAction

    @Parameter(title: "Device")
    var device: PlayOnDeviceEntity

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$action) on \(\.$device)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await PlayOnRemote.run(action, on: device.id)
        return .result()
    }
}

/// Play On for someone who works it without the app in front of them: Siri, Shortcuts, Control Center, the lock screen and the
/// Apple Watch. Each call opens the channel to the server first and answers with what stopped it.
@MainActor
enum PlayOnRemote {

    private static var service: PlayOnService { .shared }

    static func reach() async throws {
        try IntentLibrary.requireListening()
        guard service.serverName != nil else { throw IntentLibrary.fail(.noServer) }
        guard PurchaseManager.shared.includesServerSync else { throw IntentLibrary.fail(.playOnNeedsPro) }
        guard await service.reachDevices() else { throw IntentLibrary.fail(.serverUnreachable) }
    }

    /// Brings here the music of `device`, or of the one this device controls, or else of the first that plays or has some paused.
    static func playHere(from device: String?) async throws {
        IntentLibrary.note("Play Here")
        try await reach()
        let playable = service.otherDevices.map(\.id).filter(service.canPlayHere)
        guard let source = device ?? service.target.flatMap({ playable.contains($0) ? $0 : nil }) ?? playable.first else {
            throw IntentLibrary.fail(.nothingElsewhere)
        }
        try requireMusic(on: source)
        service.bringHere(from: source)
        guard await service.waitForMove() else { throw IntentLibrary.fail(.didNotMove(service.name(of: source))) }
    }

    /// Moves the music to `device` from `source`, or from whichever device the person listens on.
    static func move(from source: String? = nil, to device: String) async throws {
        IntentLibrary.note("Play on Device")
        try await reach()
        guard device == service.selfID || service.roster[device] != nil else {
            throw IntentLibrary.fail(.deviceOffline(service.name(of: device)))
        }
        await IntentLibrary.restoreSavedQueue()
        let playing = service.otherDevices.first { $0.state == .playing && $0.id != device }?.id
        let source = source ?? service.target ?? (service.localState == .playing ? nil : playing)
        guard source != device, service.move == nil else { return }
        if let source, source != service.selfID {
            try requireMusic(on: source)
            service.askToMove(from: source, to: device)
        } else {
            guard service.localState != .idle else { throw IntentLibrary.fail(.nothingPlaying) }
            service.sendMusic(to: device)
        }
        guard await service.waitForMove() else { throw IntentLibrary.fail(.didNotMove(service.name(of: device))) }
    }

    static func run(_ action: DeviceAction, on device: String) async throws {
        IntentLibrary.note("Control Device \(action.rawValue)")
        try await reach()
        try requireMusic(on: device)
        let plays = service.target == device ? service.remotePlaying : service.roster[device]?.state == .playing
        let command: PlayOn.Command = switch action {
        case .playPause: plays ? .pause : .play
        case .play: .play
        case .pause: .pause
        case .next: .next
        case .previous: .previous
        }
        if service.target == device { service.hold(command) }
        guard await send(command, to: device) else { throw IntentLibrary.fail(.serverUnreachable) }
        service.remoteDidChange()
    }

    /// Sends `command` and waits for it to leave this device.
    static func send(_ command: PlayOn.Command, to device: String) async -> Bool {
        await withCheckedContinuation { continuation in
            service.outbox.send(command, to: device) { continuation.resume(returning: $0) }
        }
    }

    static func requireMusic(on device: String) throws {
        guard let found = service.roster[device] else { throw IntentLibrary.fail(.deviceOffline(service.name(of: device))) }
        guard found.state == .playing || found.state == .paused else { throw IntentLibrary.fail(.nothingElsewhere) }
    }
}
#endif
