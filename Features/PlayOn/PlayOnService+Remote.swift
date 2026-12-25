import FlaccyCore
import FlaccyEngine
import Foundation

/// What this device asked the device it controls to change, shown at once and kept until a presence sent after the asking
/// confirms or replaces it, or until it is too old to trust.
struct PlayOnHeld {

    static let lifetimeMs: Int64 = 2_500

    struct Value<Wrapped> {
        var value: Wrapped
        var askedAt: Int64
        var expires: Int64
    }

    var state: Value<PlayOn.State>?
    var position: Value<(ms: Int64, anchor: Int64)>?
    var shuffle: Value<Bool>?
    var repeatMode: Value<PlayOn.Repeat>?
    var volume: Value<Double>?
    var sleep: Value<PlayOn.Sleep?>?
    var next: Value<[PlayOnSong]>?

    /// Lets go of everything a presence sent after it was asked for has answered.
    mutating func settle(_ presence: PlayOn.Presence) {
        if let held = state, held.askedAt <= presence.at { state = nil }
        if let held = position, held.askedAt <= presence.at { position = nil }
        if let held = shuffle, held.askedAt <= presence.at { shuffle = nil }
        if let held = repeatMode, held.askedAt <= presence.at { repeatMode = nil }
        if let held = volume, held.askedAt <= presence.at { volume = nil }
        if let held = sleep, held.askedAt <= presence.at { sleep = nil }
        if let held = next, held.askedAt <= presence.at { next = nil }
    }

    static func live<Wrapped>(_ held: Value<Wrapped>?, nowMs: Int64) -> Wrapped? {
        guard let held, held.expires > nowMs else { return nil }
        return held.value
    }
}

/// What the screens last heard about the device this one controls, so a change is announced only for what changed.
struct PlayOnSnapshot: Equatable {
    var track = ""
    var playing = false
    var queue: [String] = []
    var shuffle = false
    var repeatMode = PlayOn.Repeat.off
    var sleep: PlayOn.Sleep?
    var volume: Double?
}

extension PlayOnService {

    var remoteDevice: PlayOn.Device? {
        target.flatMap { roster[$0] }
    }

    var remoteState: PlayOn.State {
        PlayOnHeld.live(held.state, nowMs: Self.nowMs) ?? remoteDevice?.state ?? .idle
    }

    var remotePlaying: Bool {
        remoteState == .playing
    }

    var remoteDurationMs: Int64 {
        remoteDevice?.durationMs ?? 0
    }

    var remotePositionMs: Int64 {
        let nowMs = Self.nowMs
        if let held = PlayOnHeld.live(held.position, nowMs: nowMs) {
            let moved = held.ms + (remotePlaying ? max(nowMs - held.anchor, 0) : 0)
            let duration = remoteDurationMs
            return duration > 0 ? min(max(moved, 0), duration) : max(moved, 0)
        }
        guard let device = remoteDevice else { return 0 }
        if PlayOnHeld.live(held.state, nowMs: nowMs) == .paused {
            return device.position(atServer: device.at)
        }
        return device.position(atServer: serverNowMs)
    }

    var remoteShuffle: Bool {
        PlayOnHeld.live(held.shuffle, nowMs: Self.nowMs) ?? remoteDevice?.now?.shuffle ?? false
    }

    var remoteRepeat: PlayOn.Repeat {
        PlayOnHeld.live(held.repeatMode, nowMs: Self.nowMs) ?? remoteDevice?.now?.repeatMode ?? .off
    }

    /// The device's own level, or nil for one that has none to set, such as an iPhone.
    var remoteVolume: Double? {
        guard let now = remoteDevice?.now, now.can("volume") else { return nil }
        return PlayOnHeld.live(held.volume, nowMs: Self.nowMs) ?? now.volume
    }

    var remoteSleep: PlayOn.Sleep? {
        if let held = held.sleep, held.expires > Self.nowMs { return held.value }
        return remoteDevice?.now?.sleep
    }

    /// Seconds until the device's sleep timer stops it, nil when it has none or stops at the end of the song.
    var remoteSleepRemaining: TimeInterval? {
        guard case .endsAt(let ends) = remoteSleep else { return nil }
        return max(TimeInterval(ends - serverNowMs) / 1000, 0)
    }

    var remoteNext: [PlayOnSong] {
        PlayOnHeld.live(held.next, nowMs: Self.nowMs) ?? remoteDevice?.now?.next ?? []
    }

    var remoteCanEditQueue: Bool {
        remoteDevice?.now?.can("queue") ?? false
    }

    var remoteCanSleep: Bool {
        remoteDevice?.now?.can("sleep") ?? false
    }

    /// The device's song and the ones after it as this library's tracks or stand-ins, the playing one first.
    var remoteQueue: [Track] {
        guard let device = remoteDevice, let song = device.song, device.state != .idle else { return [] }
        let songs = [song] + remoteNext
        shelf.look(for: songs)
        return songs.map(shelf.track(for:))
    }

    var remoteCurrentTrack: Track? {
        guard let device = remoteDevice, let song = device.song, device.state != .idle else { return nil }
        return shelf.track(for: song)
    }

    /// The queue index on the device for entry `index` of `remoteQueue`.
    func remoteIndex(for index: Int) -> Int64 {
        (remoteDevice?.now?.index ?? 0) + Int64(index)
    }

    var remoteQueueId: String {
        remoteDevice?.now?.queueId ?? ""
    }

    /// Sends `command` to the device this one controls and shows its effect at once.
    func ask(_ command: PlayOn.Command, feedback: PlaybackFeedbackKind? = nil) {
        guard let target else { return }
        hold(command)
        outbox.send(command, to: target)
        if let feedback { AudioPlayer.local.playFeedback(feedback) }
        remoteDidChange()
        settleLater()
    }

    func hold(_ command: PlayOn.Command) {
        let askedAt = serverNowMs
        let nowMs = Self.nowMs
        let expires = nowMs + PlayOnHeld.lifetimeMs
        let position = remotePositionMs
        func anchored(_ ms: Int64) -> PlayOnHeld.Value<(ms: Int64, anchor: Int64)> {
            .init(value: (ms, nowMs), askedAt: askedAt, expires: expires)
        }
        switch command {
        case .play:
            held.position = anchored(position)
            held.state = .init(value: .playing, askedAt: askedAt, expires: expires)
        case .pause:
            held.position = anchored(position)
            held.state = .init(value: .paused, askedAt: askedAt, expires: expires)
        case .seek(let ms):
            held.position = anchored(ms)
        case .skip(let ms):
            let duration = remoteDurationMs
            let moved = max(position + ms, 0)
            held.position = anchored(duration > 0 ? min(moved, duration) : moved)
        case .shuffle(let on):
            held.shuffle = .init(value: on, askedAt: askedAt, expires: expires)
        case .repeatMode(let mode):
            held.repeatMode = .init(value: mode, askedAt: askedAt, expires: expires)
        case .volume(let value):
            held.volume = .init(value: value, askedAt: askedAt, expires: expires)
        case .sleep(let request):
            let sleep: PlayOn.Sleep? = switch request {
            case .minutes(let minutes): .endsAt(askedAt + minutes * 60_000)
            case .endOfSong: .endOfSong
            case .cancel: nil
            }
            held.sleep = .init(value: sleep, askedAt: askedAt, expires: expires)
        case .remove(let index, _):
            var next = remoteNext
            let at = Int(index - remoteIndex(for: 1))
            guard next.indices.contains(at) else { return }
            next.remove(at: at)
            held.next = .init(value: next, askedAt: askedAt, expires: expires)
        case .move(let from, let to, _):
            var next = remoteNext
            let source = Int(from - remoteIndex(for: 1))
            let destination = Int(to - remoteIndex(for: 1))
            guard next.indices.contains(source), next.indices.contains(destination) else { return }
            next.insert(next.remove(at: source), at: destination)
            held.next = .init(value: next, askedAt: askedAt, expires: expires)
        case .clearUpNext:
            held.next = .init(value: [], askedAt: askedAt, expires: expires)
        default:
            break
        }
    }

    /// Looks again once what was held has run out, in case no presence came to settle it.
    func settleLater() {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(PlayOnHeld.lifetimeMs + 100))
            self?.remoteDidChange()
        }
    }

    /// Moves the playhead of the device this one controls once the scrub rests, showing the new place at once.
    func seekRemote(to seconds: TimeInterval) {
        guard let target else { return }
        let ms = Int64(max(seconds, 0) * 1000)
        hold(.seek(ms: ms))
        remoteDidChange()
        seekDebounce?.cancel()
        seekDebounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let self, self.target == target else { return }
            self.hold(.seek(ms: ms))
            self.outbox.send(.seek(ms: ms), to: target)
            self.settleLater()
        }
    }

    /// Sets the level of the device this one controls: the first change goes at once, the rest at most four times a second
    /// while a slider moves, and the last one always.
    func setRemoteVolume(_ value: Double) {
        guard let target else { return }
        let level = min(max(value, 0), 1)
        hold(.volume(level))
        remoteDidChange()
        pendingVolume = level
        guard volumeSend == nil else { return }
        volumeSend = Task { [weak self] in
            while let self, let level = self.pendingVolume, self.target == target {
                self.pendingVolume = nil
                self.hold(.volume(level))
                self.outbox.send(.volume(level), to: target)
                self.settleLater()
                try? await Task.sleep(for: .milliseconds(250))
            }
            self?.volumeSend = nil
        }
    }

    /// Tells every screen what changed about the device this one controls, or, with `force`, that the player they show
    /// changed altogether.
    func remoteDidChange(force: Bool = false) {
        let snapshot = currentSnapshot()
        let old = posted
        posted = snapshot
        let center = NotificationCenter.default
        if force || snapshot.track != old.track { center.post(name: PlaybackEngine.trackDidChange, object: nil) }
        if force || snapshot.queue != old.queue { center.post(name: PlaybackEngine.queueDidChange, object: nil) }
        if force || snapshot.playing != old.playing { center.post(name: PlaybackEngine.playbackStateDidChange, object: nil) }
        if force || snapshot.shuffle != old.shuffle || snapshot.repeatMode != old.repeatMode {
            center.post(name: PlaybackEngine.shuffleRepeatDidChange, object: nil)
        }
        if force || snapshot.sleep != old.sleep { center.post(name: PlaybackEngine.sleepTimerDidUpdate, object: nil) }
        #if os(macOS) || os(tvOS)
        if force || snapshot.volume != old.volume { center.post(name: PlaybackEngine.volumeDidChange, object: nil) }
        #endif
        if target != nil { center.post(name: PlaybackEngine.playbackProgressDidChange, object: nil) }
        updateTicker()
    }

    private func currentSnapshot() -> PlayOnSnapshot {
        guard let target, let device = remoteDevice else { return PlayOnSnapshot(track: target ?? "") }
        let song = device.state == .idle ? nil : device.song
        let current = song.map { "\($0.songKey)|\(shelf.isInLibrary($0))" } ?? ""
        return PlayOnSnapshot(
            track: "\(target)|\(device.now?.queueId ?? "")|\(device.now?.index ?? 0)|\(current)",
            playing: remotePlaying,
            queue: [device.now?.queueId ?? "", String(device.now?.rev ?? 0)]
                + remoteNext.map { "\($0.songKey)|\(shelf.isInLibrary($0))" },
            shuffle: remoteShuffle,
            repeatMode: remoteRepeat,
            sleep: remoteSleep,
            volume: remoteVolume
        )
    }

    /// Moves the playhead on screen four times a second while the device this one controls plays.
    private func updateTicker() {
        let wanted = target != nil && remotePlaying
        if !wanted {
            ticker?.cancel()
            ticker = nil
            return
        }
        guard ticker == nil else { return }
        ticker = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                NotificationCenter.default.post(name: PlaybackEngine.playbackProgressDidChange, object: nil)
            }
        }
    }
}
