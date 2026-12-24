import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// A queue this device sent another with `load`, until that device answers and the rest of the queue has followed.
struct PlayOnOutgoing {

    enum Kind {
        /// This device's own music moves to the other device.
        case move
        /// Music the person chose here starts on the device this one controls.
        case play
    }

    let transfer: String
    let to: String
    let kind: Kind
    var rest: [[PlayOnSong]] = []
    var deadline: Task<Void, Never>?
}

/// A move this device asked another to make, until the music plays where it went.
struct PlayOnFollow {
    let from: String
    let to: String
    let askedAt: Int64
    let queueBefore: String?
    var deadline: Task<Void, Never>?
}

/// Why music did not move.
enum PlayOnRefusal {
    case none
    case busy
    case failed
    case noAnswer
    case offline

    init(reason: String?) {
        switch reason {
        case "none": self = .none
        case "busy": self = .busy
        default: self = .failed
        }
    }
}

/// What a queue is sent as: its tracks in played order, where it is, and how it plays.
private struct PlayOnSending {
    var tracks: [Track]
    var index: Int
    var positionMs: Int64
    var readAt: ContinuousClock.Instant?
    var play: Bool
    var shuffle: Bool
    var repeatMode: PlayOn.Repeat
    var context: PlayOn.Context?
}

extension PlayOnService {

    private static let followTimeout: Duration = .seconds(12)

    /// Moves this device's music to `device`: it keeps playing here until the other device answers, then pauses here and this
    /// device controls the other.
    func sendMusic(to device: String) {
        guard outgoing == nil else { return }
        let engine = AudioPlayer.local.engine
        guard engine.currentTrack != nil else { return }
        let sending = PlayOnSending(
            tracks: engine.queue, index: engine.currentIndex, positionMs: Int64(engine.currentTime * 1000), readAt: .now,
            play: engine.isPlaying, shuffle: engine.shuffleEnabled, repeatMode: PlayOn.Repeat(engine.repeatMode),
            context: PlayOn.Context(engine.playbackContext)
        )
        beginMove(Move(to: device, from: nil))
        send(sending, to: device, kind: .move)
    }

    /// Starts `tracks` on the device this one controls, the way choosing them starts them here; false when this device
    /// controls none and should play them itself.
    func playsElsewhere(_ tracks: [Track], startingAt index: Int, offset: TimeInterval, context: PlaybackContext?) -> Bool {
        guard let target, tracks.indices.contains(index) else { return false }
        if let outgoing, outgoing.kind == .move { return true }
        var ordered = tracks
        var start = index
        let shuffle = remoteShuffle
        if shuffle {
            var rest = tracks
            let chosen = rest.remove(at: index)
            ordered = [chosen] + rest.shuffled()
            start = 0
        }
        let sending = PlayOnSending(
            tracks: ordered, index: start, positionMs: Int64(max(offset, 0) * 1000), readAt: nil, play: true, shuffle: shuffle,
            repeatMode: remoteRepeat, context: context.flatMap(PlayOn.Context.init)
        )
        AudioPlayer.local.playFeedback(.medium)
        send(sending, to: target, kind: .play)
        return true
    }

    /// Adds `tracks` to the queue of the device this one controls; false when this device controls none.
    func queuesElsewhere(_ tracks: [Track], place: PlayOn.Place) -> Bool {
        guard let target else { return false }
        let root = AudioPlayer.local.libraryRoot
        AudioPlayer.local.playFeedback(.light)
        Task { [weak self] in
            let songs = await Task.detached { PlayOnLibrary.songs(for: tracks, libraryRoot: root) }.value.compactMap(\.self)
            guard let self, !songs.isEmpty, self.target == target else { return }
            self.outbox.send(.enqueue(songs: songs, place: place), to: target)
        }
        return true
    }

    private func send(_ sending: PlayOnSending, to device: String, kind: PlayOnOutgoing.Kind) {
        outgoing?.deadline?.cancel()
        let transfer = ServerSyncIDs.uuidV7(nowMs: Self.nowMs)
        outgoing = PlayOnOutgoing(transfer: transfer, to: device, kind: kind)
        let root = AudioPlayer.local.libraryRoot
        let tracks = sending.tracks
        Task { [weak self] in
            let named = await Task.detached { PlayOnLibrary.songs(for: tracks, libraryRoot: root) }.value
            self?.sendNamed(named, sending, transfer: transfer, to: device)
        }
    }

    private func sendNamed(_ named: [PlayOnSong?], _ sending: PlayOnSending, transfer: String, to device: String) {
        guard let current = outgoing, current.transfer == transfer else { return }
        var songs: [PlayOnSong] = []
        var index = 0
        for (at, song) in named.enumerated() {
            if at == sending.index { index = songs.count }
            if let song { songs.append(song) }
        }
        guard !songs.isEmpty else { return finish(current, refusal: .failed) }
        index = min(index, songs.count - 1)
        let weights = songs.map(\.weight)
        let window = PlayOnWindow.firstWindow(weights: weights, index: index)
        let rest = PlayOnWindow.chunks(weights: weights, from: window.upperBound).map { Array(songs[$0]) }
        let elapsed = sending.readAt.map { Int64((ContinuousClock.now - $0) / .milliseconds(1)) } ?? 0
        let load = PlayOn.Load(
            transfer: transfer, songs: Array(songs[window]), index: Int64(index - window.lowerBound),
            positionMs: sending.positionMs + (sending.play ? elapsed : 0), play: sending.play, shuffle: sending.shuffle,
            repeatMode: sending.repeatMode, context: sending.context, more: !rest.isEmpty
        )
        outgoing?.rest = rest
        MidgarLog.info(
            "Play On sends \(songs.count) songs to \(name(of: device)), \(window.count) at once, \(rest.count) parts after",
            category: .sync
        )
        outbox.send(.load(load), to: device) { [weak self] sent in
            guard !sent, let self, let outgoing = self.outgoing, outgoing.transfer == transfer else { return }
            self.finish(outgoing, refusal: .offline)
        }
        outgoing?.deadline = Task { [weak self] in
            try? await Task.sleep(for: PlayOnWindow.answerTimeout)
            guard !Task.isCancelled, let self, let outgoing = self.outgoing, outgoing.transfer == transfer else { return }
            self.finish(outgoing, refusal: .noAnswer)
        }
    }

    /// The other device answered a `load` this one sent.
    func answered(_ ack: PlayOn.Ack, from device: String) {
        guard let outgoing, outgoing.transfer == ack.transfer, outgoing.to == device else { return }
        guard ack.ok else { return finish(outgoing, refusal: PlayOnRefusal(reason: ack.reason)) }
        outgoing.deadline?.cancel()
        self.outgoing = nil
        let name = name(of: device)
        if outgoing.kind == .move {
            if AudioPlayer.local.engine.isPlaying { quietly { AudioPlayer.local.togglePlayPause() } }
            moveLanded = true
            beginMove(nil)
            setTarget(device)
            notify(String(localized: "Now playing on \(name)."), .success)
        }
        MidgarLog.info("\(name) took the music, \(ack.missing) songs missing there", category: .sync)
        if ack.missing > 0 {
            notify(String(localized: "\(ack.missing) songs aren't on \(name), so they were left out."), .info)
        }
        sendRest(outgoing.rest, transfer: outgoing.transfer, to: device)
    }

    private func sendRest(_ rest: [[PlayOnSong]], transfer: String, to device: String) {
        guard !rest.isEmpty else { return }
        Task { [weak self] in
            for (at, part) in rest.enumerated() {
                try? await Task.sleep(for: PlayOnWindow.extendInterval)
                guard let self, self.isOnline else { return }
                self.outbox.send(.extend(transfer: transfer, songs: part, more: at < rest.count - 1), to: device)
            }
        }
    }

    func finish(_ failed: PlayOnOutgoing, refusal: PlayOnRefusal) {
        guard let outgoing, outgoing.transfer == failed.transfer else { return }
        outgoing.deadline?.cancel()
        self.outgoing = nil
        if move?.from == nil { beginMove(nil) }
        let name = name(of: outgoing.to)
        let reason = switch refusal {
        case .none: String(localized: "\(name) doesn't have these songs.")
        case .busy: String(localized: "\(name) can't play right now.")
        case .failed: String(localized: "\(name) couldn't start the music.")
        case .noAnswer: String(localized: "\(name) didn't answer.")
        case .offline: String(localized: "\(name) is offline.")
        }
        MidgarLog.notice("Play On could not reach \(name): \(refusal)", category: .sync)
        let keeps = outgoing.kind == .move && AudioPlayer.local.engine.currentTrack != nil
        notify(keeps ? reason + " " + String(localized: "The music stays here.") : reason, .error)
    }

    /// Asks `source` to move its music to `destination`, this device or a third one, and follows the music there.
    func askToMove(from source: String, to destination: String) {
        guard !destination.isEmpty, source != destination else { return }
        follow?.deadline?.cancel()
        var follow = PlayOnFollow(
            from: source, to: destination, askedAt: serverNowMs,
            queueBefore: destination == selfID ? nil : roster[destination]?.now?.queueId
        )
        beginMove(Move(to: destination, from: source))
        outbox.send(.handoff(to: destination), to: source) { [weak self] sent in
            guard !sent, let self, let follow = self.follow, follow.from == source else { return }
            self.give(up: follow)
        }
        follow.deadline = Task { [weak self] in
            try? await Task.sleep(for: Self.followTimeout)
            guard !Task.isCancelled, let self, let follow = self.follow, follow.from == source else { return }
            self.give(up: follow)
        }
        self.follow = follow
        MidgarLog.info("Play On asked \(name(of: source)) to move its music to \(name(of: destination))", category: .sync)
    }

    /// A move this device asked for landed on another device once that device plays a queue it did not have before.
    func followIfLanded(_ presence: PlayOn.Presence) {
        guard let follow, presence.device == follow.to, presence.at >= follow.askedAt,
              presence.state == .playing || presence.state == .paused,
              presence.now.map({ $0.queueId != follow.queueBefore }) ?? true
        else { return }
        follow.deadline?.cancel()
        self.follow = nil
        moveLanded = true
        beginMove(nil)
        setTarget(follow.to)
        notify(String(localized: "Now playing on \(name(of: follow.to))."), .success)
    }

    /// A move this device asked for landed here.
    func arrivedHere() {
        guard let follow, follow.to == selfID else { return }
        follow.deadline?.cancel()
        self.follow = nil
        moveLanded = true
        beginMove(nil)
    }

    func give(up stalled: PlayOnFollow) {
        guard let follow, follow.from == stalled.from, follow.to == stalled.to else { return }
        follow.deadline?.cancel()
        self.follow = nil
        beginMove(nil)
        notify(String(localized: "\(name(of: follow.from)) didn't move the music."), .error)
    }
}
