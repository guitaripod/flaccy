#if FLACCY_MUSIC_VIDEO
import Foundation

/// How a song's time runs against its video's, stretch by stretch: a video may open before the song does, leave a verse out or
/// stop for a scene. The Linux app's `TimeMap`, as the server sends it.
nonisolated struct VideoTimeline: Equatable, Sendable {

    nonisolated struct Segment: Decodable, Equatable, Sendable {
        /// Where the stretch begins in the song.
        let start: TimeInterval
        /// What to add to `start` for the same moment in the video.
        let offset: TimeInterval
        /// Seconds of video for each second of the song.
        let rate: Double
    }

    private let segments: [Segment]

    init(_ segments: [Segment]) {
        self.segments = segments.filter { $0.rate > 0 }.sorted { $0.start < $1.start }
    }

    private func segment(at time: TimeInterval) -> Segment {
        segments.last { $0.start <= time } ?? segments.first ?? Segment(start: 0, offset: 0, rate: 1)
    }

    /// Where the video is while the song is at `time`. Before its beginning or after its end it has no picture.
    func videoTime(at time: TimeInterval) -> TimeInterval {
        let segment = segment(at: time)
        return segment.start + segment.offset + segment.rate * (time - segment.start)
    }

    func rate(at time: TimeInterval) -> Double {
        segment(at: time).rate
    }
}

/// Keeps the picture on the music. A small gap is closed by running the video a little faster or slower, which nobody sees; a
/// large one by a jump, and jumps keep their distance. The Linux app's `Governor`, number for number.
nonisolated struct VideoGovernor {

    enum Correction: Equatable {
        case rate(Double)
        case jump
    }

    static let locked: TimeInterval = 0.06
    static let jumpsFrom: TimeInterval = 0.75
    static let furthestRate = 0.08
    private static let closesIn: TimeInterval = 5
    private static let betweenJumps: TimeInterval = 2.5
    private static let smallestChange = 0.0005

    private var rate = 1.0
    private var jumpedAt: TimeInterval?

    /// What to do about a video `drift` seconds ahead of the music, or nil when nothing has to change. `base` is the speed the
    /// video runs at in this stretch of the song.
    mutating func step(drift: TimeInterval, now: TimeInterval, base: Double) -> Correction? {
        if abs(drift) >= Self.jumpsFrom, jumpedAt.map({ now - $0 >= Self.betweenJumps }) ?? true {
            jumped(now: now, rate: base)
            return .jump
        }
        let nudge = abs(drift) <= Self.locked ? 1 : min(max(1 - drift / Self.closesIn, 1 - Self.furthestRate), 1 + Self.furthestRate)
        let wanted = base * nudge
        guard abs(wanted - rate) >= Self.smallestChange else { return nil }
        rate = wanted
        return .rate(wanted)
    }

    /// Called after a jump this did not order.
    mutating func jumped(now: TimeInterval, rate: Double) {
        self.rate = rate
        jumpedAt = now
    }

    /// The music itself was sent somewhere else, so the picture may follow at once.
    mutating func followAtOnce() {
        jumpedAt = nil
    }
}
#endif
