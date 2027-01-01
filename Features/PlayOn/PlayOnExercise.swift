#if DEBUG
import AVFoundation
import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore
#if os(iOS)
import UIKit
#endif

/// Drives Play On end to end against a real Flaccy Server and logs `PLAY ON EXERCISE PASSED` or `PLAY ON EXERCISE FAILED: <step>`.
/// Launch with `--exercise-play-on` and `FLACCY_PLAY_ON_SERVERS="<link> <link>"`, two `flaccy://server` links from
/// `flaccy-server enroll`, on a library holding `PlayOnExercise/` (six songs of at least two minutes, tagged with one album).
///
/// The app is one device, connected with the first link the way a person connects it; the exercise plays a second device with
/// the second link, a throwaway engine and its own live channel, scripted frame by frame with the shared Play On model. It
/// checks that each sees the other, moves the music there, works every control and sees each command arrive as the protocol
/// says, plays chosen music there, pulls the music back, and that a refusal, a missing answer and a device leaving all leave
/// the music where it should be. It runs only on a device with no Flaccy Server of its own, and ends by disconnecting the server
/// and deleting the songs it used.
@MainActor
enum PlayOnExercise {

    static let launchArgument = "--exercise-play-on"
    static let environmentKey = "FLACCY_PLAY_ON_SERVERS"

    private struct Failure: Error {
        let step: String
    }

    #if os(iOS)
    /// The player, whose volume bar is worked as a finger works it.
    static weak var screen: PlayerContainerViewController?
    #endif

    static func runIfRequested() {
        guard CommandLine.arguments.contains(launchArgument) else { return }
        Task {
            if let connected = ServerSyncService.engine.connectedServer {
                guard links().contains(where: { sameServer($0.baseURL, connected.url) }) else {
                    MidgarLog.error("PLAY ON EXERCISE FAILED: this device already has a Flaccy Server, and the exercise connects its own", category: .sync)
                    return
                }
                await leaveNoTrace()
            }
            do {
                try await run()
                MidgarLog.info("PLAY ON EXERCISE PASSED", category: .sync)
            } catch let failure as Failure {
                MidgarLog.error("PLAY ON EXERCISE FAILED: \(failure.step)", category: .sync)
            } catch {
                MidgarLog.error("PLAY ON EXERCISE FAILED: \(error.localizedDescription)", category: .sync)
            }
            await leaveNoTrace()
        }
    }

    /// Opens the live channel the way an app in front does. A system alert waiting for the person, such as another device's
    /// sign-in, leaves a phone's app inactive for as long as nobody answers it, and the channel would wait with it.
    private static func openAsIfInFront() {
        ServerSyncLifecycle.shared.connected()
        ServerSyncLifecycle.shared.becameActive()
    }

    private static func links() -> [FlaccyServerLink] {
        (ProcessInfo.processInfo.environment[environmentKey] ?? "").split(separator: " ").compactMap {
            FlaccyServerLink(text: String($0))
        }
    }

    private static func sameServer(_ one: URL, _ other: URL) -> Bool {
        one.host == other.host && one.port == other.port
    }

    /// Puts the device back as the exercise found it: the server it connected disconnected, its library row removed with its
    /// songs, and the six songs in `PlayOnExercise/` deleted. A device still connected to the exercise's own server after an
    /// interrupted run is put back the same way before the next run starts.
    private static func leaveNoTrace() async {
        if let record = FlaccyServerLibrary.record() {
            do {
                try await RemoteServers.shared.remove(id: record.id)
            } catch {
                MidgarLog.error("PLAY ON EXERCISE could not remove \(record.name): \(error)", category: .sync)
            }
        }
        if ServerSyncService.engine.connectedServer != nil {
            do {
                try await ServerSyncService.engine.disconnect()
            } catch {
                MidgarLog.error("PLAY ON EXERCISE could not disconnect: \(error)", category: .sync)
            }
            ServerSyncLifecycle.shared.disconnected()
            FlaccyServerStatusStore.shared.forgetServer()
        }
        await Library.shared.deleteTracks(songs())
        let servers = ServerSyncService.engine.connectedServer == nil && FlaccyServerLibrary.record() == nil ? 0 : 1
        let files = songs().filter { FileManager.default.fileExists(atPath: $0.fileURL.path) }.count
        MidgarLog.info("PLAY ON EXERCISE left \(servers) Flaccy Servers and \(files) of its song files", category: .sync)
    }

    private static var service: PlayOnService { .shared }
    private static var player: AudioPlaying { AudioPlayer.shared }

    private static func run() async throws {
        if CommandLine.arguments.contains("--skip-keychain") { RemoteCredentialStore.shared.useMemoryBackend() }
        let links = Self.links()
        try expect(links.count == 2, "\(environmentKey) holds two flaccy://server links")
        try await waitFor("the library lists the six songs in PlayOnExercise") { songs().count == 6 }
        let tracks = songs()

        _ = try await FlaccyServerSetupGateway().connect(link: links[0], deviceName: "Play On Phone")
        openAsIfInFront()
        try await waitFor("this device's live channel opens") { service.isAvailable }
        let selfID = try require(service.selfID, "this device has an id")
        step("this device is online as \(selfID)")

        let peer = try await PlayOnPeer.connect(link: links[1])
        defer { Task { await peer.close() } }
        try await waitFor("the other device's live channel opens") { peer.isOpen }
        await peer.presence(state: .idle, song: nil, positionMs: 0, now: peer.now())
        try await waitFor("this device lists the other by name and kind") {
            service.otherDevices.contains { $0.id == peer.id } && service.name(of: peer.id) == PlayOnPeer.name
                && service.kind(of: peer.id) == .mac
        }
        step("this device sees \(PlayOnPeer.name)")

        try await seesThisDevicePlay(tracks, peer: peer)
        let moved = try await movesTheMusic(tracks, to: peer, selfID: selfID)
        try await showsTheOtherDevice(tracks, peer: peer, songs: moved.songs)
        try await worksEveryControl(tracks, peer: peer)
        try await playsChosenMusicThere(tracks, peer: peer)
        try await bringsTheMusicBack(tracks, peer: peer, songs: moved.songs, selfID: selfID)
        try await worksForAHandElsewhere(peer: peer, songs: moved.songs, selfID: selfID)
        try await offersTheMusicPlayingElsewhere(peer: peer, songs: moved.songs, selfID: selfID)
        try await keepsTheMusicHereWhenRefused(peer: peer, selfID: selfID)
        try await letsGoOfADeviceThatLeaves(peer: peer)
        if AudioPlayer.local.engine.isPlaying { AudioPlayer.local.togglePlayPause() }
    }

    private static func songs() -> [Track] {
        Library.shared.allTracks
            .filter { LibraryPaths.relativePath(of: $0.fileURL).hasPrefix("PlayOnExercise/") }
            .sorted { $0.trackNumber < $1.trackNumber }
    }

    private static func seesThisDevicePlay(_ tracks: [Track], peer: PlayOnPeer) async throws {
        player.play(tracks, startingAt: 1)
        let presence = try await peer.presence(from: service.selfID ?? "") {
            $0.state == .playing && $0.song?.title == tracks[1].title
        }
        let now = try require(presence.now, "this device's presence carries now")
        try expect(now.count == 6 && now.index == 1, "now places the song in its queue (\(now.index) of \(now.count))")
        try expect(now.next.map(\.title) == tracks[2...].map(\.title), "now lists what plays next")
        try expect(now.kind == PlayOnService.ownKind && !now.queueId.isEmpty && now.can("queue"), "now names the kind, queue and caps")
        step("the other device sees this one play \(tracks[1].title)")
    }

    private static func movesTheMusic(_ tracks: [Track], to peer: PlayOnPeer, selfID: String) async throws -> PlayOn.Load {
        let engine = AudioPlayer.local.engine
        try await waitFor("this device is heard past 1.5 s") { engine.currentTime >= 1.5 }
        try expect(service.board.lead == .send && service.board.places.contains(peer.id), "the other device is a place to send the music")
        let heardMs = Int64(engine.currentTime * 1000)
        service.send(to: peer.id)
        let load = try await peer.command(from: selfID) { if case .load = $0 { true } else { false } }
        guard case .load(let moved) = load else { throw Failure(step: "a load arrived") }
        try expect(moved.songs.map(\.title) == tracks.map(\.title), "the whole queue went in order")
        try expect(moved.index == 1 && moved.play && !moved.more, "the load starts the playing song, playing")
        try expect(
            abs(moved.positionMs - heardMs) <= 400, "the load carries where the song was (\(moved.positionMs) ms, heard to \(heardMs) ms)"
        )
        try expect(AudioPlayer.local.engine.isPlaying, "this device keeps playing until the answer")
        await peer.send(.ack(PlayOn.Ack(transfer: moved.transfer, ok: true, reason: nil, missing: 0)), to: selfID)
        try await waitFor("this device pauses and controls the other") {
            !AudioPlayer.local.engine.isPlaying && service.target == peer.id && service.move == nil
        }
        try expect(AudioPlayer.local.engine.currentTrack?.fileURL == tracks[1].fileURL, "this device kept its queue")
        step("the music moved at \(moved.positionMs) ms")
        return moved
    }

    private static func showsTheOtherDevice(_ tracks: [Track], peer: PlayOnPeer, songs: [PlayOnSong]) async throws {
        peer.queue = Array(songs)
        peer.index = 1
        await peer.presence(state: .playing, song: songs[1], positionMs: 5_000, now: peer.now())
        try await waitFor("the screens show the other device's song, playing, from this library") {
            player.currentTrack?.fileURL == tracks[1].fileURL && player.isPlaying && player.queue.count == 5
        }
        try expect((5...9).contains(player.currentTime), "the playhead moves on from where the other device said (\(player.currentTime))")
        try await waitFor("Up Next is the other device's, from this library") { player.queue.map(\.fileURL) == tracks[1...].map(\.fileURL) }
        step("this device shows \(PlayOnPeer.name)'s song at \(player.currentTime) s")
    }

    private static func worksEveryControl(_ tracks: [Track], peer: PlayOnPeer) async throws {
        let selfID = service.selfID ?? ""
        player.togglePlayPause()
        try expect(!player.isPlaying, "pause shows at once")
        try await peer.expect(.pause, from: selfID)
        player.togglePlayPause()
        try await peer.expect(.play, from: selfID)
        player.nextTrack()
        try await peer.expect(.next, from: selfID)
        player.previousTrack()
        try await peer.expect(.previous, from: selfID)
        player.seek(to: 10)
        player.seek(to: 42)
        try expect(Int(player.currentTime) == 42, "a seek shows at once (\(player.currentTime))")
        try await peer.expect(.seek(ms: 42_000), from: selfID)
        player.toggleShuffle()
        try expect(player.shuffleEnabled, "shuffle shows at once")
        try await peer.expect(.shuffle(on: true), from: selfID)
        player.cycleRepeatMode()
        try await peer.expect(.repeatMode(.all), from: selfID)
        player.setSleepTimer(minutes: 15)
        try expect((895...900).contains(player.sleepTimerRemaining ?? 0), "the sleep timer shows at once")
        try await peer.expect(.sleep(.minutes(15)), from: selfID)
        player.cancelSleepTimer()
        try await peer.expect(.sleep(.cancel), from: selfID)
        player.jumpToIndex(2)
        try await peer.expect(.jump(index: 3, queueId: peer.queueId), from: selfID)
        player.removeFromQueue(at: 3)
        try expect(player.queue.count == 4, "a removed song leaves Up Next at once")
        try await peer.expect(.remove(index: 4, queueId: peer.queueId), from: selfID)
        player.moveInQueue(from: 1, to: 2)
        try await peer.expect(.move(from: 2, to: 3, queueId: peer.queueId), from: selfID)
        player.insertNext(tracks[0])
        let enqueued = try await peer.command(from: selfID) { if case .enqueue = $0 { true } else { false } }
        guard case .enqueue(let added, let place) = enqueued else { throw Failure(step: "an enqueue arrived") }
        try expect(added.map(\.title) == [tracks[0].title] && place == .next, "Play Next sends the song")
        player.clearUpNext()
        try expect(player.queue.count == 1, "Clear Up Next shows at once")
        try await peer.expect(.clearUpNext, from: selfID)
        #if os(macOS)
        player.volume = 0.3
        try await peer.expect(.volume(0.3), from: selfID)
        #else
        try await dragsTheOtherDevicesVolume(peer: peer, selfID: selfID)
        #endif
        peer.shuffle = true
        await peer.presence(state: .playing, song: peer.queue[1], positionMs: 42_000, now: peer.now())
        try await Task.sleep(for: .milliseconds(500))
        try expect(peer.errors.isEmpty, "the server refused nothing (\(peer.errors))")
        step("every control reached the other device")
    }

    #if os(iOS)
    /// Works the volume bar of the player, not the sheet's, and checks that the other device is asked and this one is left alone.
    private static func dragsTheOtherDevicesVolume(peer: PlayOnPeer, selfID: String) async throws {
        let screen = try require(screen, "the player")
        screen.expand()
        try await Task.sleep(for: .seconds(1))
        let bar = screen.debugNowPlayingController.volume.bar
        try expect(bar.window != nil && bar.isEnabled && bar.bounds.width > 0, "the player's volume bar can be worked")
        try expect(abs(bar.level - 0.5) < 0.001, "the player's volume bar shows the other device's level (\(bar.level))")
        let own = AVAudioSession.sharedInstance().outputVolume
        let width = bar.bounds.width
        bar.beginDrag(at: width * 0.9)
        bar.drag(to: width * 0.7)
        bar.endDrag()
        try expect(abs(bar.level - 0.3) < 0.001, "the bar follows the finger by as far as it moved (\(bar.level))")
        _ = try await peer.command(from: selfID) { if case .volume(let level) = $0 { abs(level - 0.3) < 0.001 } else { false } }
        try expect(AVAudioSession.sharedInstance().outputVolume == own, "this device's own volume stays where it was")
        step("the player's volume bar works the other device")
        screen.collapse()
    }
    #endif

    private static func playsChosenMusicThere(_ tracks: [Track], peer: PlayOnPeer) async throws {
        let selfID = service.selfID ?? ""
        player.play(tracks, startingAt: 3)
        let command = try await peer.command(from: selfID) { if case .load = $0 { true } else { false } }
        guard case .load(let load) = command else { throw Failure(step: "a load arrived") }
        try expect(load.songs.count == 6 && load.songs[Int(load.index)].title == tracks[3].title, "the chosen song starts there")
        try expect(load.play && load.shuffle, "it plays, shuffled as the other device was")
        await peer.send(.ack(PlayOn.Ack(transfer: load.transfer, ok: true, reason: nil, missing: 0)), to: selfID)
        try await Task.sleep(for: .milliseconds(400))
        try expect(service.target == peer.id && !AudioPlayer.local.engine.isPlaying, "this device still controls the other")
        step("chosen music plays on the other device")
    }

    private static func bringsTheMusicBack(_ tracks: [Track], peer: PlayOnPeer, songs: [PlayOnSong], selfID: String) async throws {
        peer.shuffle = false
        await peer.presence(state: .playing, song: songs[2], positionMs: 30_000, now: peer.now())
        try await Task.sleep(for: .milliseconds(300))
        try expect(service.board.places.first == .some(nil), "this device is the first place the music can go")
        service.send(to: nil)
        try await peer.expect(.handoff(to: selfID), from: selfID)
        let transfer = ServerSyncIDs.uuidV7(nowMs: PlayOnService.nowMs)
        let stranger = PlayOnSong(songKey: "00000000000000000000000000000000", title: "Nowhere Song", artist: "Nobody", album: "None")
        await peer.send(.load(PlayOn.Load(
            transfer: transfer, songs: Array(songs[0..<4]), index: 2, positionMs: 30_000, play: true, shuffle: false,
            repeatMode: .off, context: PlayOn.Context(kind: "album", title: tracks[0].albumTitle), more: true
        )), to: selfID)
        let ack = try await peer.command(from: selfID) { if case .ack = $0 { true } else { false } }
        guard case .ack(let answer) = ack else { throw Failure(step: "an answer arrived") }
        try expect(answer.transfer == transfer && answer.ok && answer.missing == 0, "this device took the music (\(answer))")
        await peer.send(.extend(transfer: transfer, songs: Array(songs[4...]) + [stranger], more: false), to: selfID)
        let engine = AudioPlayer.local.engine
        try await waitFor("the rest of the queue follows") { engine.queue.count == 6 }
        try expect(engine.isPlaying && engine.currentTrack?.fileURL == tracks[2].fileURL, "this device plays the song it was sent")
        try expect((30...34).contains(engine.currentTime), "it starts where the other device was (\(engine.currentTime))")
        try expect(service.target == nil && service.move == nil, "this device controls itself again")
        step("the music came back at \(engine.currentTime) s")
    }

    /// Siri, Shortcuts and the watch work the other device while this one plays its own music and takes control of nothing.
    private static func worksForAHandElsewhere(peer: PlayOnPeer, songs: [PlayOnSong], selfID: String) async throws {
        await peer.presence(state: .playing, song: songs[2], positionMs: 30_000, now: peer.now())
        try await waitFor("this device hears the other play") { service.roster[peer.id]?.state == .playing }
        try await PlayOnRemote.run(.playPause, on: peer.id)
        try await peer.expect(.pause, from: selfID)
        #if os(iOS)
        let look = try await wrist(.look, on: nil)
        try expect(look.devices.map(\.id) == [selfID, peer.id] && look.devices[0].isPhone, "the watch lists this iPhone and the other device")
        try expect(look[peer.id]?.title == songs[2].title && look[peer.id]?.volume == 0.5, "the watch hears the other device's song and level")
        _ = try await wrist(.volume(0.25), on: peer.id)
        try await peer.expect(.volume(0.25), from: selfID)
        _ = try await wrist(.next, on: peer.id)
        try await peer.expect(.next, from: selfID)
        let paused = try await wrist(.pause, on: selfID)
        try expect(!AudioPlayer.local.engine.isPlaying && paused[selfID]?.isPlaying == false, "the watch pauses this iPhone")
        #else
        AudioPlayer.local.togglePlayPause()
        #endif
        try expect(service.target == nil, "a hand elsewhere takes control of nothing here")
        step("shortcuts and the watch work the other device")
    }

    #if os(iOS)
    private static func wrist(_ action: WristRemote.Action, on device: String?) async throws -> WristRemote.State {
        let request = WristRemote.encode(WristRemote.Request(action, device: device))
        let answer = await WatchPlayOnBridge.answer(request.map { [SyncKeys.wristRemote: $0] } ?? [:])
        let state = try require(WristRemote.decode(WristRemote.State.self, from: answer[SyncKeys.wristRemote]), "an answer to the watch")
        try expect(state.problem == nil, "the watch hears no problem (\(String(describing: state.problem)))")
        return state
    }
    #endif

    /// A quiet device offers what another plays, puts the offer away when asked, and brings the music here in one press.
    private static func offersTheMusicPlayingElsewhere(peer: PlayOnPeer, songs: [PlayOnSong], selfID: String) async throws {
        try await waitFor("a quiet device offers the music the other plays") { service.offer == peer.id }
        try expect(service.offerCard?.title == songs[2].title, "the offer names the song")
        service.declineOffer()
        try expect(service.offer == nil, "an offer put away stays away")
        await peer.presence(state: .paused, song: songs[2], positionMs: 31_000, now: peer.now())
        try await waitFor("the other device pauses") { service.roster[peer.id]?.state == .paused }
        await peer.presence(state: .playing, song: songs[2], positionMs: 31_000, now: peer.now())
        try await waitFor("the offer comes back when the music starts again") { service.offer == peer.id }
        let taking = Task { try await PlayOnRemote.playHere(from: nil) }
        try await peer.expect(.handoff(to: selfID), from: selfID)
        await peer.send(.load(PlayOn.Load(
            transfer: ServerSyncIDs.uuidV7(nowMs: PlayOnService.nowMs), songs: songs, index: 2, positionMs: 31_000, play: true,
            shuffle: false, repeatMode: .off, context: nil, more: false
        )), to: selfID)
        let ack = try await peer.command(from: selfID) { if case .ack = $0 { true } else { false } }
        guard case .ack(let answer) = ack, answer.ok else { throw Failure(step: "Play Here takes the music") }
        try await taking.value
        let engine = AudioPlayer.local.engine
        try expect(engine.isPlaying && engine.queue.count == songs.count, "Play Here plays the other device's queue here")
        try expect(service.offer == nil, "a device that plays offers nothing")
        step("Play Here brought the music at \(engine.currentTime) s")
    }

    private static func keepsTheMusicHereWhenRefused(peer: PlayOnPeer, selfID: String) async throws {
        let engine = AudioPlayer.local.engine
        let stranger = PlayOnSong(songKey: "11111111111111111111111111111111", title: "Elsewhere", artist: "Nobody")
        let transfer = ServerSyncIDs.uuidV7(nowMs: PlayOnService.nowMs)
        await peer.send(.load(PlayOn.Load(
            transfer: transfer, songs: [stranger], index: 0, positionMs: 0, play: true, shuffle: false, repeatMode: .off,
            context: nil, more: false
        )), to: selfID)
        let ack = try await peer.command(from: selfID) { if case .ack = $0 { true } else { false } }
        guard case .ack(let answer) = ack else { throw Failure(step: "an answer arrived") }
        try expect(!answer.ok && answer.reason == "none", "songs this device lacks are refused as none (\(answer))")
        try expect(engine.isPlaying && engine.queue.count == 6, "the music here plays on")

        await peer.presence(state: .idle, song: nil, positionMs: 0, now: peer.now())
        try await Task.sleep(for: .milliseconds(300))
        service.send(to: peer.id)
        let load = try await peer.command(from: selfID) { if case .load = $0 { true } else { false } }
        guard case .load(let moved) = load else { throw Failure(step: "a load arrived") }
        await peer.send(.ack(PlayOn.Ack(transfer: moved.transfer, ok: false, reason: "busy", missing: 0)), to: selfID)
        try await waitFor("a busy device leaves the music here") { service.move == nil }
        try expect(engine.isPlaying && service.target == nil, "the music plays on here after a refusal")

        service.send(to: peer.id)
        _ = try await peer.command(from: selfID) { if case .load = $0 { true } else { false } }
        try await waitFor("an unanswered move gives up", timeout: 12) { service.move == nil }
        try expect(engine.isPlaying && service.target == nil, "the music plays on here after no answer")
        step("refusals and silence leave the music here")
    }

    private static func letsGoOfADeviceThatLeaves(peer: PlayOnPeer) async throws {
        service.control(peer.id)
        try expect(service.target == peer.id, "this device controls the other without moving anything")
        await peer.close()
        try await waitFor("a device that leaves is let go") { service.target == nil && !service.otherDevices.contains { $0.id == peer.id } }
        step("the other device left and this one plays its own music again")
    }

    private static func waitFor(_ what: String, timeout: TimeInterval = 20, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { throw Failure(step: what) }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private static func step(_ text: String) {
        MidgarLog.info("Play On exercise: \(text)", category: .sync)
    }

    private static func expect(_ condition: Bool, _ what: String) throws {
        guard condition else { throw Failure(step: what) }
    }

    private static func require<T>(_ value: T?, _ what: String) throws -> T {
        guard let value else { throw Failure(step: what) }
        return value
    }

    /// The second device: a throwaway engine enrolled with its own link, its own live channel, and every frame it hears.
    @MainActor
    final class PlayOnPeer {

        static let name = "Exercise Mac"

        let id: String
        private let channel: FlaccyServerLiveChannel
        private let folder: URL
        private(set) var frames: [PlayOnJSON] = []
        private(set) var isOpen = false
        private var listening: Task<Void, Never>?
        var queue: [PlayOnSong] = []
        var index = 0
        var shuffle = false
        let queueId = UUID().uuidString

        var errors: [String] {
            frames.filter { $0["t"].string == "error" }.compactMap { $0["code"].string }
        }

        private init(id: String, channel: FlaccyServerLiveChannel, folder: URL, stream: AsyncStream<FlaccyServerLiveChannel.Event>) {
            self.id = id
            self.channel = channel
            self.folder = folder
            listening = Task { [weak self] in
                for await event in stream { self?.hear(event) }
            }
        }

        static func connect(link: FlaccyServerLink) async throws -> PlayOnPeer {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("flaccy-play-on-peer-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let database = try DatabaseManager(path: folder.appendingPathComponent("library.sqlite").path)
            let tokens = PeerTokens()
            let engine = ServerSyncEngine(
                database: database,
                configuration: ServerSyncConfiguration(
                    transports: FlaccyServerTransports(), tokens: tokens, backoff: .none, platform: "macos",
                    localChangeDelaySeconds: 0.2
                )
            )
            let connection = try await engine.connect(link: link, deviceName: name)
            guard let server = engine.connectedServer else { throw Failure(step: "the other device connected") }
            let (stream, continuation) = AsyncStream.makeStream(of: FlaccyServerLiveChannel.Event.self)
            let channel = FlaccyServerLiveChannel(
                baseURL: connection.baseURL, trust: server.trust, token: { tokens.current }, onPoke: {},
                onEvent: { continuation.yield($0) }
            )
            await channel.start()
            return PlayOnPeer(id: server.deviceID, channel: channel, folder: folder, stream: stream)
        }

        private func hear(_ event: FlaccyServerLiveChannel.Event) {
            switch event {
            case .opened: isOpen = true
            case .closed: isOpen = false
            case .frame(let frame): frames.append(frame)
            }
        }

        func close() async {
            await channel.stop()
            listening?.cancel()
            isOpen = false
            try? FileManager.default.removeItem(at: folder)
        }

        func now() -> PlayOn.Now {
            var now = PlayOn.Now()
            now.name = Self.name
            now.kind = .mac
            now.durationMs = queue.indices.contains(index) ? queue[index].durationMs : 0
            now.volume = 0.5
            now.shuffle = shuffle
            now.queueId = queueId
            now.rev = 1
            now.index = Int64(index)
            now.count = Int64(queue.count)
            now.next = Array(queue.dropFirst(index + 1).prefix(PlayOn.nextLimit))
            now.caps = ["volume", "queue", "sleep"]
            return now
        }

        func presence(state: PlayOn.State, song: PlayOnSong?, positionMs: Int64, now: PlayOn.Now) async {
            _ = await channel.send(PlayOn.presenceFrame(state: state, song: song, positionMs: positionMs, now: now))
        }

        func send(_ command: PlayOn.Command, to device: String) async {
            _ = await channel.send(command.frame(to: device))
        }

        /// Waits for a presence from `device` that `matches`, newest first.
        func presence(from device: String, matching: (PlayOn.Presence) -> Bool) async throws -> PlayOn.Presence {
            var found: PlayOn.Presence?
            try await PlayOnExercise.waitFor("the other device hears a matching presence from this one") {
                found = frames.reversed().compactMap(PlayOn.Presence.init(frame:)).first { $0.device == device && matching($0) }
                return found != nil
            }
            return try PlayOnExercise.require(found, "a presence")
        }

        /// Waits for the next command from `device` that `matches`, and takes it and every frame before it off the pile.
        func command(from device: String, matching: (PlayOn.Command) -> Bool) async throws -> PlayOn.Command {
            var found: (at: Int, command: PlayOn.Command)?
            try await PlayOnExercise.waitFor("the other device hears a matching command") {
                for (at, frame) in frames.enumerated() {
                    guard let received = PlayOn.Received(frame: frame), received.from == device, matching(received.command) else { continue }
                    found = (at, received.command)
                    return true
                }
                return false
            }
            let match = try PlayOnExercise.require(found, "a command")
            frames.removeFirst(match.at + 1)
            return match.command
        }

        func expect(_ command: PlayOn.Command, from device: String) async throws {
            let heard = try await self.command(from: device) { $0.name == command.name }
            try PlayOnExercise.expect(heard == command, "the other device heard \(command.name) as \(command.args.text), not \(heard.args.text)")
        }
    }

    private final class PeerTokens: ServerTokenStore, @unchecked Sendable {
        private let lock = NSLock()
        private var stored: String?

        var current: String? { lock.withLock { stored } }

        func token(serverID: String) -> String? { current }

        func setToken(_ token: String, serverID: String) throws {
            lock.withLock { stored = token }
        }

        func removeToken(serverID: String) {
            lock.withLock { stored = nil }
        }
    }
}
#endif
