import Foundation

/// What the floating lyrics show at one moment.
public enum FloatingLyricsScene: Equatable, Sendable {

    /// The song's name beside its cover.
    case card
    /// The words, with the line that leads and every line that sounds.
    case words(primary: Int, sung: Set<Int>)
}

/// When the floating lyrics of one song change, as a pure function of the song's own time. Mirrored in Rust as
/// `linux/shared/src/lyrics/floating.rs`.
public struct FloatingLyricsTimeline: Equatable, Sendable {

    /// What shows at a moment, and what it still comes from while it moves.
    public struct Moment: Equatable, Sendable {
        public var now: FloatingLyricsScene
        public var before: FloatingLyricsScene?
        /// How far it has got from one to the other, from 0 to 1.
        public var share: Double

        public init(now: FloatingLyricsScene, before: FloatingLyricsScene?, share: Double) {
            self.now = now
            self.before = before
            self.share = share
        }

        public var moves: Bool { before != nil }
    }

    /// How long before its first line a song's name gives way to its words.
    public static let leadIn: TimeInterval = 4
    public static let moves: TimeInterval = 0.45

    public var document: LyricsDocument?
    /// The person's correction, positive when every line comes later.
    public var offset: TimeInterval

    public init(document: LyricsDocument? = nil, offset: TimeInterval = 0) {
        self.document = document
        self.offset = offset
    }

    /// Whether there are words to follow at all.
    public var sings: Bool { document?.hasSynced ?? false }

    public func moment(at position: TimeInterval) -> Moment {
        let time = position - offset
        guard let changed = lastChange(before: time), time - changed < Self.moves else { return Moment(now: scene(at: time), before: nil, share: 1) }
        let before = scene(at: changed - 0.001), now = scene(at: time)
        return before == now ? Moment(now: now, before: nil, share: 1) : Moment(now: now, before: before, share: max(time - changed, 0) / Self.moves)
    }

    /// The next time after `position` at which something may begin to move, so that nobody has to look before it.
    public func nextChange(after position: TimeInterval) -> TimeInterval? {
        guard let document, let first = firstWords else { return nil }
        let time = position - offset
        guard time >= first - Self.leadIn else { return first - Self.leadIn + offset }
        return document.lines.lazy.flatMap { [$0.start, $0.end] }.filter { $0 > time }.min().map { $0 + offset }
    }

    /// When the singing begins. What is played before it is a line of its own in the lyrics, without words.
    private var firstWords: TimeInterval? {
        document?.lines.first { !$0.isInterlude }?.start
    }

    private func scene(at time: TimeInterval) -> FloatingLyricsScene {
        guard let document, let first = firstWords, time >= first - Self.leadIn else { return .card }
        return .words(primary: document.primaryIndex(at: time) ?? 0, sung: Set(document.highlighted(at: time)))
    }

    /// The last time anything changed: the words came, a line began, or one that sounded beside another ended.
    private func lastChange(before time: TimeInterval) -> TimeInterval? {
        guard let document, let first = firstWords, time >= first - Self.leadIn else { return nil }
        let primary = document.primaryIndex(at: time) ?? 0
        let near = document.lines[max(primary - LyricsDocument.overlapLookback, 0)...primary]
        return (near.flatMap { [$0.start, $0.end] } + [first - Self.leadIn]).filter { $0 <= time }.max()
    }
}
