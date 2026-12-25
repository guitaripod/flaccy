import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// Tells the person's other devices what this one plays (docs/server/PROTOCOL.md section 9.1): when the channel opens, on every
/// change of state, song, queue, shuffle, repeat, sleep timer or volume, after a seek, and every thirty seconds while it plays.
/// Changes that land together go out as one frame, and a frame that says nothing new is not sent.
@MainActor
final class PlayOnPresencePublisher {

    private static let coalesce: Duration = .milliseconds(120)
    private static let seekTolerance: Int64 = 1_500
    private static let nameCapacity = 2_000

    private var names: [URL: PlayOnSong] = [:]
    private var lastFrame: PlayOnJSON?
    private var lastPosition: (ms: Int64, atMs: Int64, playing: Bool)?
    private var sleepEndsAt: Int64?
    private var pending: Task<Void, Never>?
    private var pendingForce = false
    private var heartbeat: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    func start() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        var changes = [
            PlaybackEngine.trackDidChange, PlaybackEngine.queueDidChange, PlaybackEngine.shuffleRepeatDidChange,
            PlaybackEngine.sleepTimerDidUpdate, PlaybackEngine.queueRestoreDidFinish,
        ]
        #if os(macOS) || os(tvOS)
        changes.append(PlaybackEngine.volumeDidChange)
        #endif
        for name in changes {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.publish(force: false) }
            })
        }
        observers.append(center.addObserver(forName: PlaybackEngine.playbackStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.playbackStateChanged() }
        })
        observers.append(center.addObserver(forName: PlaybackEngine.playbackProgressDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.publishIfSought() }
        })
    }

    /// Forgets what was last said, for a channel that closed: the next one hears everything again.
    func forget() {
        lastFrame = nil
        lastPosition = nil
    }

    func publish(force: Bool) {
        pendingForce = pendingForce || force
        guard pending == nil else { return }
        pending = Task { [weak self] in
            try? await Task.sleep(for: Self.coalesce)
            await self?.send()
        }
    }

    private var wasPlaying = false

    private func playbackStateChanged() {
        let playing = AudioPlayer.local.engine.isPlaying
        if playing != wasPlaying {
            wasPlaying = playing
            PlayOnService.shared.localPlaybackChanged()
            if playing { startHeartbeat() } else { stopHeartbeat() }
        }
        publish(force: false)
    }

    private func startHeartbeat() {
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(PlayOn.heartbeatMs))
                guard !Task.isCancelled else { return }
                self?.publish(force: true)
            }
        }
    }

    private func stopHeartbeat() {
        heartbeat?.cancel()
        heartbeat = nil
    }

    /// Publishes when the playhead is far from where the last frame said it would be: a seek, a skip, or a song started over.
    private func publishIfSought() {
        guard let lastPosition, PlayOnService.shared.isOnline else { return }
        let engine = AudioPlayer.local.engine
        let expected = lastPosition.ms + (lastPosition.playing ? PlayOnService.nowMs - lastPosition.atMs : 0)
        let actual = Int64(engine.currentTime * 1000)
        if abs(actual - expected) > Self.seekTolerance { publish(force: false) }
    }

    private func send() async {
        defer { pending = nil }
        let service = PlayOnService.shared
        guard service.isOnline else { return }
        let engine = AudioPlayer.local.engine
        let wanted = [engine.currentTrack].compactMap(\.self) + upcoming(engine)
        await name(wanted)
        let force = pendingForce
        pendingForce = false
        let frame = frame(engine, service: service)
        let positionMs = Int64(engine.currentTime * 1000)
        guard force || frame != lastFrame else { return }
        if await service.sendPresence(withPosition(frame, positionMs)) {
            lastFrame = frame
            lastPosition = (positionMs, PlayOnService.nowMs, engine.isPlaying)
        }
    }

    /// The frame without its position, which moves every moment, so two frames compare by what they say.
    private func frame(_ engine: PlaybackEngine, service: PlayOnService) -> PlayOnJSON {
        let state = service.localState
        let current = engine.currentTrack
        var now = PlayOn.Now()
        now.name = service.ownName
        now.kind = PlayOnService.ownKind
        now.durationMs = current == nil ? 0 : Int64((engine.duration * 1000).rounded())
        #if os(macOS) || os(tvOS)
        now.volume = Double(engine.volume)
        #endif
        now.shuffle = engine.shuffleEnabled
        now.repeatMode = PlayOn.Repeat(engine.repeatMode)
        now.queueId = engine.queueIdentity
        now.rev = engine.queueRevision
        now.index = Int64(engine.currentIndex)
        now.count = Int64(engine.queue.count)
        now.next = upcoming(engine).compactMap { names[$0.fileURL] }
        now.context = PlayOn.Context(engine.playbackContext)
        now.format = current.flatMap(Self.format)
        now.sleep = sleep(engine)
        now.caps = Self.caps
        return PlayOn.presenceFrame(state: state, song: current.flatMap { names[$0.fileURL] }, positionMs: 0, now: now)
    }

    private func withPosition(_ frame: PlayOnJSON, _ positionMs: Int64) -> PlayOnJSON {
        guard case .object(var object) = frame else { return frame }
        object["positionMs"] = .int(max(positionMs, 0))
        return .object(object)
    }

    private func upcoming(_ engine: PlaybackEngine) -> [Track] {
        guard engine.queue.indices.contains(engine.currentIndex) else { return [] }
        return Array(engine.queue[(engine.currentIndex + 1)...].prefix(PlayOn.nextLimit))
    }

    private func name(_ tracks: [Track]) async {
        let unnamed = tracks.filter { names[$0.fileURL] == nil }
        guard !unnamed.isEmpty else { return }
        let root = AudioPlayer.local.libraryRoot
        let songs = await Task.detached { PlayOnLibrary.songs(for: unnamed, libraryRoot: root) }.value
        if names.count > Self.nameCapacity { names.removeAll() }
        for (track, song) in zip(unnamed, songs) {
            if let song { names[track.fileURL] = song }
        }
    }

    /// When the sleep timer ends, fixed at the moment it was set, so a frame does not change with every tick of the countdown.
    private func sleep(_ engine: PlaybackEngine) -> PlayOn.Sleep? {
        if engine.sleepAtEndOfTrack {
            sleepEndsAt = nil
            return .endOfSong
        }
        guard let remaining = engine.sleepTimerRemaining else {
            sleepEndsAt = nil
            return nil
        }
        let ends = PlayOnService.shared.serverNowMs + Int64(remaining * 1000)
        if let known = sleepEndsAt, abs(known - ends) < 2_500 { return .endsAt(known) }
        sleepEndsAt = ends
        return .endsAt(ends)
    }

    private static var caps: [String] {
        #if os(macOS) || os(tvOS)
        ["volume", "queue", "sleep"]
        #else
        ["queue", "sleep"]
        #endif
    }

    /// The song's file as a short line, such as "FLAC · 24/96".
    nonisolated static func format(of track: Track) -> String? {
        guard let codec = track.codec, !codec.isEmpty else { return nil }
        guard let rate = track.sampleRate, rate > 0 else { return codec }
        let kilohertz = (Double(rate) / 1000).formatted(.number.precision(.fractionLength(0...1)))
        guard let depth = track.bitDepth, depth > 0 else { return "\(codec) · \(kilohertz) kHz" }
        return "\(codec) · \(depth)/\(kilohertz)"
    }
}
