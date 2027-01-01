import CoreMedia
import FlaccyCore
import FlaccyEngine
import FlaccyResonance
import Foundation
import QuartzCore

/// Tells the player's water what is heard: the song, the one that follows it without a gap, and the clock of whatever plays
/// it, this device or the one Play On controls. Nothing is asked while nobody looks.
final class PlayerWaterFeed: NSObject {

    weak var water: ResonanceWaterView? {
        didSet {
            fed = nil
            musicDidChange()
        }
    }

    var isInSight = false {
        didSet { if isInSight { musicDidChange() } }
    }

    /// What the water was told last.
    private struct Fed {
        var song: ResonanceSong
        var next: ResonanceSong?
        var timebase: CMTimebase?
        var isPlaying: Bool
    }

    private var fed: Fed?
    private var files: [URL: (file: URL?, at: CFTimeInterval)] = [:]

    /// How often a song with no file on the device is looked for again, as while a stream is on its way into the cache.
    private static let lookAgain: CFTimeInterval = 2

    override init() {
        super.init()
        let center = NotificationCenter.default
        for name in [
            AudioPlayer.trackDidChange, AudioPlayer.playbackStateDidChange, AudioPlayer.queueDidChange,
            AudioPlayer.shuffleRepeatDidChange, AudioPlayer.playbackProgressDidChange, PlayOnService.didChange,
        ] {
            center.addObserver(self, selector: #selector(musicDidChange), name: name, object: nil)
        }
    }

    /// Looks at what plays, and passes it on when it is not what the water knows. The song's clock is there a moment after
    /// the song, and its length with it, so this is asked with every tick of the progress as well.
    @objc private func musicDidChange() {
        guard isInSight, let water else { return }
        let player = AudioPlayer.shared
        guard let track = player.currentTrack else {
            if fed != nil { water.play(nil, isPlaying: false) }
            fed = nil
            return
        }
        if PlayOnService.shared.target != nil {
            feed(water, elsewhere: track, from: player)
        } else {
            feed(water, here: track)
        }
    }

    private func feed(_ water: ResonanceWaterView, here track: Track) {
        let engine = AudioPlayer.local.engine
        let window = engine.playingWindow
        let length = engine.duration
        let song = song(track, begins: window.start, ends: window.stop ?? (length > 0 ? length : nil))
        let next = engine.upcoming.map { self.song($0.track, begins: $0.start, ends: $0.stop ?? ($0.track.duration > 0 ? $0.track.duration : nil)) }
        let timebase = engine.playingTimebase
        if let fed, fed.song == song, fed.next == next, fed.timebase === timebase, fed.isPlaying == engine.isPlaying { return }
        fed = Fed(song: song, next: next, timebase: timebase, isPlaying: engine.isPlaying)
        let score = timebase.map { ResonanceScore(song: song, next: next, clock: ResonanceTimebaseClock($0)) }
        water.play(score, isPlaying: engine.isPlaying)
    }

    /// A song another device plays is followed by what that device says of it now and then.
    private func feed(_ water: ResonanceWaterView, elsewhere track: Track, from player: AudioPlaying) {
        let song = song(track, begins: 0, ends: player.duration > 0 ? player.duration : nil)
        let clock = ResonanceReportedClock(second: player.currentTime, moment: CACurrentMediaTime(), isRunning: player.isPlaying)
        fed = Fed(song: song, next: nil, timebase: nil, isPlaying: player.isPlaying)
        water.play(ResonanceScore(song: song, clock: clock), isPlaying: player.isPlaying)
    }

    private func song(_ track: Track, begins: TimeInterval, ends: TimeInterval?) -> ResonanceSong {
        ResonanceSong(name: track.fileURL.absoluteString, file: file(of: track.fileURL), begins: begins, ends: ends)
    }

    /// The song's file on the device, looked up once a song.
    private func file(of track: URL) -> URL? {
        let now = CACurrentMediaTime()
        if let known = files[track], known.file != nil || now - known.at < Self.lookAgain { return known.file }
        let file = ScanJournal.isQuarantined(track) ? nil : RemoteStreamCache.shared.readableFile(for: track)
        if files.count > 8 { files.removeAll() }
        files[track] = (file, now)
        return file
    }
}
