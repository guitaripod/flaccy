import AVFoundation

/// Bounded retry state for a smooth seek waiting for its player item to
/// become the queue player's current item during the auto-advance window.
public struct SeekRetryState: Equatable, Sendable {
    public let maxAttempts: Int
    public private(set) var attempts: Int = 0

    public init(maxAttempts: Int = 8) {
        self.maxAttempts = max(1, maxAttempts)
    }

    public var isExhausted: Bool { attempts >= maxAttempts }

    public mutating func nextAttempt() -> Bool {
        guard attempts < maxAttempts else { return false }
        attempts += 1
        return true
    }
}

@MainActor
struct PendingSmoothSeek {
    let serial: Int
    let item: AVPlayerItem
    let target: CMTime
    let tolerance: CMTime
    let completion: @MainActor (Bool) -> Void
    var retry: SeekRetryState
}
