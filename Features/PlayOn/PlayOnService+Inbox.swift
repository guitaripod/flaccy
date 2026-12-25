import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// A queue another device is moving here: the `extend` frames that come while this device still looks for the first songs
/// wait here, and are added in order once the queue plays.
struct PlayOnIncoming {
    var queueIdentity: String?
    var waiting: [(songs: [PlayOnSong], more: Bool)] = []
    var appending = false
}

extension PlayOnService {

    /// Carries out a command another device sent this one.
    func run(_ received: PlayOn.Received) {
        let command = received.command
        if command != .refresh {
            MidgarLog.info("Play On heard \(command.name) from \(name(of: received.from))", category: .sync)
        }
        switch command {
        case .refresh: publisher.publish(force: true)
        case .load(let load): take(load, from: received.from, sentAt: received.sentAt)
        case .extend(let transfer, let songs, let more): extend(transfer, songs: songs, more: more)
        case .ack(let ack): answered(ack, from: received.from)
        case .handoff(let destination): handOff(to: destination)
        case .enqueue(let songs, let place): enqueue(songs, place: place)
        default: quietly { obey(command) }
        }
    }

    /// Runs `body` without the taps the player gives a hand on this device, since the hand is on another.
    func quietly(_ body: () -> Void) {
        let player = AudioPlayer.local
        let wasMuted = player.feedbackMuted
        player.feedbackMuted = true
        defer { player.feedbackMuted = wasMuted }
        body()
    }

    /// Works this device's own player for a hand that is on the person's watch.
    func workOwnPlayer(_ command: PlayOn.Command) {
        quietly { obey(command) }
    }

    private func obey(_ command: PlayOn.Command) {
        let player = AudioPlayer.local
        let engine = player.engine
        switch command {
        case .play:
            if !engine.isPlaying, engine.currentTrack != nil { player.togglePlayPause() }
        case .pause:
            if engine.isPlaying { player.togglePlayPause() }
        case .next:
            player.nextTrack()
        case .previous:
            player.previousTrack()
        case .seek(let ms):
            if engine.currentTrack != nil { player.seek(to: TimeInterval(ms) / 1000) }
        case .skip(let ms):
            engine.skip(by: TimeInterval(ms) / 1000)
        case .volume(let value):
            setOwnVolume(value)
        case .shuffle(let on):
            if engine.shuffleEnabled != on { player.toggleShuffle() }
        case .repeatMode(let mode):
            for _ in 0..<3 where engine.repeatMode != mode.mode { player.cycleRepeatMode() }
        case .jump(let index, let queueId):
            guard engine.queueIdentity == queueId else { return refuseStale(command) }
            player.jumpToIndex(Int(index))
        case .remove(let index, let queueId):
            guard engine.queueIdentity == queueId else { return refuseStale(command) }
            player.removeFromQueue(at: Int(index))
        case .move(let from, let to, let queueId):
            guard engine.queueIdentity == queueId else { return refuseStale(command) }
            player.moveInQueue(from: Int(from), to: Int(to))
        case .clearUpNext:
            player.clearUpNext()
        case .sleep(let request):
            switch request {
            case .minutes(let minutes): player.setSleepTimer(minutes: Int(minutes))
            case .endOfSong: player.setSleepTimerEndOfTrack()
            case .cancel: player.cancelSleepTimer()
            }
        default:
            break
        }
    }

    private func setOwnVolume(_ value: Double) {
        #if os(macOS) || os(tvOS)
        let level = min(max(value, 0), 1)
        AudioPlayer.local.engine.glideVolume(to: Float(level))
        levelWasTurned?(level)
        #endif
    }

    /// A queue command for a queue this device has since replaced is dropped, and the sender hears the queue as it is now.
    private func refuseStale(_ command: PlayOn.Command) {
        MidgarLog.notice("Play On dropped \(command.name) for a queue that was replaced", category: .sync)
        publisher.publish(force: true)
    }

    private func enqueue(_ songs: [PlayOnSong], place: PlayOn.Place) {
        Task { [weak self] in
            let records = await Task.detached { PlayOnLibrary.records(for: songs, refreshingKeys: true) }.value
            let tracks = AudioPlayer.local.engine.tracks(from: records).compactMap(\.self)
            guard let self, !tracks.isEmpty else { return }
            self.quietly {
                switch place {
                case .next: for track in tracks.reversed() { AudioPlayer.local.insertNext(track) }
                case .last: for track in tracks { AudioPlayer.local.addToQueue(track) }
                }
            }
        }
    }

    /// Plays the queue another device moved here and answers it: which songs were found, or why it could not play.
    private func take(_ load: PlayOn.Load, from sender: String, sentAt: Int64) {
        let heard = ContinuousClock.now
        let transit = max(serverNowMs - sentAt, 0)
        incoming = [load.transfer: PlayOnIncoming()]
        Task { [weak self] in
            let records = await Task.detached { PlayOnLibrary.records(for: load.songs, refreshingKeys: true) }.value
            self?.adopt(load, records: records, from: sender, waitedMs: transit + Int64((ContinuousClock.now - heard) / .milliseconds(1)))
        }
    }

    private func adopt(_ load: PlayOn.Load, records: [TrackRecord?], from sender: String, waitedMs: Int64) {
        let engine = AudioPlayer.local.engine
        let found = engine.tracks(from: records)
        let kept = found.compactMap(\.self)
        let missing = Int64(found.count - kept.count)
        guard let start = PlayOnWindow.startIndex(found: found.map { $0 != nil }, index: Int(load.index)) else {
            incoming[load.transfer] = nil
            MidgarLog.notice("Play On had none of the \(found.count) songs \(name(of: sender)) sent", category: .sync)
            return answer(load.transfer, to: sender, ok: false, reason: "none", missing: missing)
        }
        let index = Int(load.index)
        let startsOnTheSong = found.indices.contains(index) && found[index] != nil
        let catchUp = load.play ? min(waitedMs, 10_000) : 0
        let positionMs = startsOnTheSong ? load.positionMs + catchUp : 0
        do {
            try engine.adoptQueue(
                kept, startingAt: start, position: TimeInterval(positionMs) / 1000, play: load.play, shuffle: load.shuffle,
                repeatMode: load.repeatMode.mode, context: load.context?.playbackContext, restFollows: load.more
            )
        } catch {
            incoming[load.transfer] = nil
            MidgarLog.notice("Play On could not take the music from \(name(of: sender)): \(error)", category: .sync)
            return answer(load.transfer, to: sender, ok: false, reason: error == .busy ? "busy" : "failed", missing: missing)
        }
        incoming[load.transfer]?.queueIdentity = engine.queueIdentity
        setTarget(nil)
        arrivedHere()
        answer(load.transfer, to: sender, ok: true, reason: nil, missing: missing)
        notify(String(localized: "Now playing here, from \(name(of: sender))."), .success)
        if load.more { appendWaiting(load.transfer) } else { incoming[load.transfer] = nil }
    }

    private func extend(_ transfer: String, songs: [PlayOnSong], more: Bool) {
        guard incoming[transfer] != nil else { return }
        incoming[transfer]?.waiting.append((songs, more))
        appendWaiting(transfer)
    }

    /// Adds the next waiting part of a moved queue, one at a time and in order, unless the queue was replaced meanwhile.
    private func appendWaiting(_ transfer: String) {
        guard var state = incoming[transfer], let identity = state.queueIdentity, !state.appending, !state.waiting.isEmpty
        else { return }
        let (songs, more) = state.waiting.removeFirst()
        state.appending = true
        incoming[transfer] = state
        Task { [weak self] in
            let records = await Task.detached { PlayOnLibrary.records(for: songs, refreshingKeys: false) }.value
            guard let self else { return }
            let engine = AudioPlayer.local.engine
            guard engine.queueIdentity == identity else {
                self.incoming[transfer] = nil
                return
            }
            engine.appendAdopted(engine.tracks(from: records).compactMap(\.self), isLast: !more)
            self.incoming[transfer]?.appending = false
            if more { self.appendWaiting(transfer) } else { self.incoming[transfer] = nil }
        }
    }

    private func answer(_ transfer: String, to device: String, ok: Bool, reason: String?, missing: Int64) {
        outbox.send(.ack(PlayOn.Ack(transfer: transfer, ok: ok, reason: reason, missing: missing)), to: device)
    }

    /// Another device asked this one to move its music to `destination`.
    private func handOff(to destination: String) {
        guard destination != selfID, AudioPlayer.local.engine.currentTrack != nil else {
            MidgarLog.notice("Play On was asked to move music this device does not have", category: .sync)
            return
        }
        sendMusic(to: destination)
    }
}
