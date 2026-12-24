import AVFoundation
import MidgarCore
import FlaccyCore

extension PlaybackEngine {

    #if os(macOS)
    static let volumeDefaultsKey = "flaccy.mac.volume"

    public static let volumeDidChange = Notification.Name("PlayerVolumeDidChange")

    /// App-level output volume driving `AVQueuePlayer.volume`, persisted across
    /// launches; the desktop convention, leaving hardware volume untouched.
    public var volume: Float {
        get {
            guard UserDefaults.standard.object(forKey: Self.volumeDefaultsKey) != nil else { return 0.8 }
            return min(1, max(0, UserDefaults.standard.float(forKey: Self.volumeDefaultsKey)))
        }
        set {
            keepVolume(newValue)
            player?.volume = volume
        }
    }

    /// Sets the volume at once for everyone who reads it, and lets the sound get there over a glide, for the levels
    /// another device sends.
    public func glideVolume(to level: Float) {
        keepVolume(level)
        guard let start = player?.volume else { return }
        let end = volume
        volumeGlide = Task { [weak self] in
            for step in 1...PlayOnVolumeGlide.steps {
                try? await Task.sleep(for: PlayOnVolumeGlide.stepLength)
                guard !Task.isCancelled else { return }
                self?.player?.volume = PlayOnVolumeGlide.level(from: start, to: end, step: step)
            }
        }
    }

    private func keepVolume(_ level: Float) {
        volumeGlide?.cancel()
        UserDefaults.standard.set(min(1, max(0, level)), forKey: Self.volumeDefaultsKey)
        postOnMain(Self.volumeDidChange)
    }
    #endif
}
