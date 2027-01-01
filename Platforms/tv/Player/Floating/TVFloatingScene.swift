import FlaccyCore
import UIKit

/// What the floating picture shows at one moment.
nonisolated enum TVFloatingScene: Equatable, Sendable {

    /// The song's name beside its cover.
    case card
    /// The words, with the line that leads and every line that sounds.
    case words(primary: Int, sung: Set<Int>)
}

/// Everything the floating picture shows over one song. It goes from the main thread to the compositor's queue whole and is never
/// changed, and its pictures and colours are immutable, which the compiler cannot see.
nonisolated struct TVFloatingFilm: @unchecked Sendable {

    /// A moment of the film: what it shows, and what it still comes from while it moves.
    struct Moment: Equatable {
        var now: TVFloatingScene
        var before: TVFloatingScene?
        /// How far it has got from one to the other, from 0 to 1.
        var share: Double
    }

    /// How long before its first line a song's name gives way to its words.
    static let leadIn: TimeInterval = 4
    static let moves: TimeInterval = 0.45

    /// Tells one film from another.
    let id: Int
    var title: String
    var artist: String
    /// Why there are no words to follow.
    var note: String?
    var cover: UIImage?
    /// The two lights of the cover, as behind every page of the app.
    var lights: [UIColor]
    var document: LyricsDocument?
    /// The person's correction, positive when every line comes later.
    var offset: TimeInterval = 0

    func moment(at position: TimeInterval) -> Moment {
        let time = position - offset
        guard let changed = lastChange(before: time), time - changed < Self.moves else { return Moment(now: scene(at: time), before: nil, share: 1) }
        let before = scene(at: changed - 0.001), now = scene(at: time)
        return before == now ? Moment(now: now, before: nil, share: 1) : Moment(now: now, before: before, share: max(time - changed, 0) / Self.moves)
    }

    /// When the singing begins. What is played before it is a line of its own in the lyrics, without words.
    private var firstWords: TimeInterval? {
        document?.lines.first { !$0.isInterlude }?.start
    }

    private func scene(at time: TimeInterval) -> TVFloatingScene {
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
