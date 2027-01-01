import Foundation

/// Decides what is to be laid on the tape, and where: a little more of the song whenever the tape runs short, the next song
/// right behind it, silence when nothing sounds, and everything from this moment on anew when the song has jumped. It is
/// asked every frame and nearly always has nothing to say.
struct ResonancePlan {
    enum Order: Equatable {
        /// Nothing is heard from one of the tape's columns up to another.
        case silence(from: Int, until: Int)
        /// `columns` of a song from its column `first` on, heard from the tape's column `at` on.
        case sound(ResonanceSong, first: Int, columns: Int, at: Int, start: Start)
    }

    /// How a piece of sound comes in.
    enum Start: Equatable {
        /// Right behind what was there before it.
        case along
        /// After a pause or a jump, where its waves swell up instead of standing there at once.
        case swelling
        /// When somebody starts to look: the water is laid as if it had moved all along, from the waves about to leave the
        /// screen on.
        case opening
    }

    private struct Line: Equatable {
        var song: ResonanceSong
        /// The song's column is the tape's less this.
        var shift: Int
        /// The tape's column it is heard from.
        var from: Int
    }

    private var line: Line?
    private var following: Line?
    private var laid: Int?
    private var start = Start.along
    /// The column of the last frame.
    private var last: Int?

    /// A column this far ahead of the frame being drawn has not been read by any frame yet.
    static let lead = 4
    /// How much of the tape behind a moment the water still reads: the time its slowest waves take to leave the screen.
    static let behind = 300
    /// The tape holds at least this much of what is to come.
    static let ahead = 300
    private static let firstLength = 90
    private static let length = 240
    /// How long the next song may take to be reported once the last one has ended.
    private static let handover = 90
    /// With no frame for so many columns nobody was looking.
    private static let blink = 60

    /// The song whose waves leave the cover now.
    var song: ResonanceSong? { line?.song }

    /// - Parameters:
    ///   - column: the tape's column on screen.
    ///   - second: what the song's clock says, nil while it stands still.
    mutating func orders(at column: Double, second: Double?, score: ResonanceScore?) -> [Order] {
        let now = Int(column.rounded(.down))
        var orders: [Order] = []
        open(now, &orders)
        if let score, let second {
            let shift = Int((column - second * Double(ResonanceStretch.columnsPerSecond)).rounded())
            follow(score, shift: shift, now: now)
        } else {
            stop(now, &orders)
        }
        extend(now, next: score?.next, &orders)
        return orders
    }

    /// Clears what can be seen of the tape at the first frame, and at the first one after a while in which nobody looked.
    private mutating func open(_ now: Int, _ orders: inout [Order]) {
        defer { last = now }
        guard last.map({ now - $0 > Self.blink || now < $0 }) ?? true else { return }
        orders.append(.silence(from: now - Self.behind, until: now + Self.lead))
        laid = now + Self.lead
        line = nil
        following = nil
        start = .opening
    }

    private mutating func stop(_ now: Int, _ orders: inout [Order]) {
        guard !isHandingOver(now) else { return }
        start = .swelling
        guard line != nil else { return }
        line = nil
        following = nil
        guard let laid, laid > now + Self.lead else { return }
        orders.append(.silence(from: now + Self.lead, until: laid))
    }

    /// Between the end of one song and the report of the next, the first one's clock stands still and means nothing.
    private func isHandingOver(_ now: Int) -> Bool {
        guard let following else { return false }
        return now >= following.from - 12 && now < following.from + Self.handover
    }

    private mutating func follow(_ score: ResonanceScore, shift: Int, now: Int) {
        let looseness = score.clock.looseness
        if let following, following.song == score.song, abs(following.shift - shift) <= looseness {
            line = following
            self.following = nil
            return
        }
        guard let line, line.song == score.song, abs(line.shift - shift) <= looseness,
              following.map({ now < $0.from + Self.handover }) ?? true
        else {
            if start != .opening { start = .swelling }
            let from = start == .opening ? now - Self.behind : now + Self.lead
            self.line = Line(song: score.song, shift: shift, from: from)
            following = nil
            laid = from
            return
        }
        if following == nil { self.line?.shift = shift }
        if let following, following.song != score.next, following.from > now + Self.lead {
            laid = following.from
            self.following = nil
        }
    }

    private mutating func extend(_ now: Int, next: ResonanceSong?, _ orders: inout [Order]) {
        while let from = laid, from < now + Self.ahead {
            guard let playing = following ?? line else {
                orders.append(.silence(from: from, until: from + Self.length))
                laid = from + Self.length
                continue
            }
            var until = from + length(of: start)
            if following == nil, let next, let ends = playing.song.ends {
                let end = playing.shift + Self.columns(ends)
                if until >= end {
                    following = Line(song: next, shift: max(end, from) - Self.columns(next.begins), from: max(end, from))
                    until = max(end, from)
                }
            }
            if until > from {
                orders.append(.sound(playing.song, first: from - playing.shift, columns: until - from, at: from, start: start))
                start = .along
            }
            laid = until
        }
    }

    /// The first piece is short, so that it is there soon.
    private func length(of start: Start) -> Int {
        switch start {
        case .along: Self.length
        case .swelling: Self.firstLength
        case .opening: Self.behind + Self.firstLength
        }
    }

    private static func columns(_ seconds: Double) -> Int {
        Int((seconds * Double(ResonanceStretch.columnsPerSecond)).rounded())
    }
}

extension ResonancePlan.Order {
    /// Whether it lays the water for somebody who has just begun to look.
    var isOpening: Bool {
        if case .sound(_, _, _, _, .opening) = self { return true }
        return false
    }
}
