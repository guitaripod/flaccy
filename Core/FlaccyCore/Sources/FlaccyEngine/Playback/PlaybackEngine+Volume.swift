import AVFoundation
import MidgarCore
import FlaccyCore

extension PlaybackEngine {

    #if os(macOS) || os(tvOS)
    #if os(macOS)
    static let volumeDefaultsKey = "flaccy.mac.volume"
    private static let firstVolume: Float = 0.8
    #else
    static let volumeDefaultsKey = "flaccy.tv.volume"
    private static let firstVolume: Float = 1
    #endif

    public static let volumeDidChange = Notification.Name("PlayerVolumeDidChange")

    /// App-level output volume driving `AVQueuePlayer.volume`, persisted across
    /// launches, leaving the hardware's volume untouched: the desktop convention, and on an Apple TV the only level an
    /// app can turn. A television starts at full, since its own remote is what people turn it with.
    public var volume: Float {
        get {
            guard UserDefaults.standard.object(forKey: Self.volumeDefaultsKey) != nil else { return Self.firstVolume }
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
