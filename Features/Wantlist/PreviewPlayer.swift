import AVFoundation
import FlaccyCore
import Foundation
import MidgarCore

/// Plays half a minute of songs the library does not have. The queue is paused and otherwise left alone, and the player
/// stops by itself after the last clip. While a clip is on it stands where the playing song stands, in the mini player, the
/// Mac's bar and the system's own controls, so it can be paused from anywhere.
final class PreviewPlayer {

    /// Half a minute of a song: the name whoever asks for it knows it by, and what is said of it while it plays.
    nonisolated struct Clip: Hashable, Sendable {
        let key: String
        let url: URL
        let title: String
        let artist: String
        /// The album of Discover's it is from, `nil` for a song of the Wantlist.
        let album: Discover.Album?
    }

    /// What a play button, a key or the lock screen may ask of the clip that is on.
    enum Command {
        case play
        case pause
        case toggle
        case next
        case previous
        case seek(TimeInterval)
    }

    static let shared = PreviewPlayer()

    /// Posted when a clip starts, is paused, goes on, gives way to the next one or stops.
    static let didChange = Notification.Name("PreviewPlayerDidChange")
    /// Posted a few times a second while a clip plays.
    static let didProgress = Notification.Name("PreviewPlayerDidProgress")
    /// Posted when none of the clips asked for could be played.
    static let didFail = Notification.Name("PreviewPlayerDidFail")

    /// How far into a clip Previous still means the clip before it.
    private static let startsAgainAfter: TimeInterval = 3
    private static let progressSteps = CMTime(value: 1, timescale: 4)

    private var player: AVPlayer?
    private var itemObservers: [NSObjectProtocol] = []
    private var status: NSKeyValueObservation?
    private var ticks: Any?
    private var clips: [Clip] = []
    private var place = 0
    /// Whether any of `clips` has been heard.
    private var hasPlayed = false
    private(set) var isPaused = false
    /// Whether the music the clips paused goes on after them.
    private var owesMusic = false

    private init() {
        NotificationCenter.default.addObserver(forName: AudioPlayer.playbackStateDidChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                if AudioPlayer.local.isPlaying { PreviewPlayer.shared.stop() }
            }
        }
        #if canImport(UIKit)
        pauseWhenTheSystemDoes()
        #endif
    }

    /// The clip that is on, paused or not.
    var current: Clip? { clips.indices.contains(place) ? clips[place] : nil }

    var currentKey: String? { current?.key }

    var isPlaying: Bool { current != nil && !isPaused }

    var hasNext: Bool { place + 1 < clips.count }

    /// Whether the clip that is on belongs to the album with this id.
    func isOn(album id: String) -> Bool { current?.album?.id == id }

    func toggle(_ clip: Clip) {
        if currentKey == clip.key { obey(.toggle) } else { play([clip]) }
    }

    /// Plays `clips` one after the other in place of whatever clip was on. With `handsMusicBack` the music they pause goes on
    /// after them.
    func play(_ clips: [Clip], handsMusicBack: Bool = false) {
        let owedMusic = owesMusic
        letGo()
        guard !clips.isEmpty else { return changed() }
        owesMusic = handsMusicBack && (owedMusic || AudioPlayer.local.isPlaying)
        if AudioPlayer.local.isPlaying { AudioPlayer.local.togglePlayPause() }
        AudioPlayer.local.activateAudioSession()
        self.clips = clips
        hasPlayed = false
        start(0)
    }

    func stop() {
        guard current != nil else { return }
        let owesMusic = owesMusic
        letGo()
        changed()
        if owesMusic, !AudioPlayer.local.isPlaying { AudioPlayer.local.togglePlayPause() }
    }

    /// Does what is asked of the clip that is on, and answers whether there was one to ask.
    @discardableResult
    func obey(_ command: Command) -> Bool {
        guard current != nil else { return false }
        switch command {
        case .play: setPaused(false)
        case .pause: setPaused(true)
        case .toggle: setPaused(!isPaused)
        case .next: if hasNext { start(place + 1) } else { stop() }
        case .previous: if currentTime < Self.startsAgainAfter, place > 0 { start(place - 1) } else { seek(to: 0) }
        case .seek(let time): seek(to: time)
        }
        return true
    }

    var currentTime: TimeInterval {
        let time = player?.currentTime().seconds ?? 0
        return time.isFinite ? max(time, 0) : 0
    }

    var duration: TimeInterval {
        guard let duration = player?.currentItem?.duration, duration.isNumeric else { return 0 }
        return duration.seconds
    }

    /// How much of the clip has been heard, from 0 to 1.
    var progress: Double {
        duration > 0 ? min(currentTime / duration, 1) : 0
    }

    private func setPaused(_ pauses: Bool) {
        guard pauses != isPaused, let player else { return }
        isPaused = pauses
        if pauses {
            player.pause()
        } else {
            AudioPlayer.local.activateAudioSession()
            player.play()
        }
        changed()
    }

    private func seek(to time: TimeInterval) {
        let target = CMTime(seconds: min(max(time, 0), max(duration, 0)), preferredTimescale: 600)
        player?.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.changed() }
        }
    }

    private func start(_ place: Int) {
        forgetItem()
        self.place = place
        isPaused = false
        guard let clip = current else { return stop() }
        let item = AVPlayerItem(url: clip.url)
        follow(item)
        let player = player ?? makePlayer()
        player.replaceCurrentItem(with: item)
        player.play()
        changed()
        MidgarLog.info("Preview started: \(clip.key)", category: .playback)
    }

    private func makePlayer() -> AVPlayer {
        let fresh = AVPlayer()
        ticks = fresh.addPeriodicTimeObserver(forInterval: Self.progressSteps, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isPlaying else { return }
                NotificationCenter.default.post(name: Self.didProgress, object: self)
            }
        }
        player = fresh
        return fresh
    }

    private func follow(_ item: AVPlayerItem) {
        let center = NotificationCenter.default
        itemObservers = [
            center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.hasPlayed = true
                    self?.goOn()
                }
            },
            center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.passOver() }
            },
        ]
        status = item.observe(\.status) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor in
                guard let self, self.player?.currentItem === item else { return }
                self.passOver()
            }
        }
    }

    private func goOn() {
        if hasNext { start(place + 1) } else { stop() }
    }

    /// Leaves a clip that cannot be played for the next one, and says so when it was the last and none was heard.
    private func passOver() {
        MidgarLog.error("Preview failed: \(currentKey ?? ""), \(player?.currentItem?.error?.localizedDescription ?? "no reason given")", category: .playback)
        let isLost = !hasNext && !hasPlayed
        goOn()
        if isLost { NotificationCenter.default.post(name: Self.didFail, object: self) }
    }

    private func forgetItem() {
        itemObservers.forEach(NotificationCenter.default.removeObserver)
        itemObservers = []
        status = nil
    }

    private func letGo() {
        forgetItem()
        if let ticks { player?.removeTimeObserver(ticks) }
        ticks = nil
        player?.pause()
        player = nil
        (clips, place, isPaused, owesMusic) = ([], 0, false, false)
    }

    private func changed() {
        AudioPlayer.local.updateNowPlayingInfo()
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    #if canImport(UIKit)
    /// A call, another app's sound or headphones pulled out silence the clip; this keeps what is shown of it true.
    private func pauseWhenTheSystemDoes() {
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            guard note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue else { return }
            MainActor.assumeIsolated { _ = PreviewPlayer.shared.obey(.pause) }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { note in
            guard note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            MainActor.assumeIsolated { _ = PreviewPlayer.shared.obey(.pause) }
        }
    }
    #endif
}
