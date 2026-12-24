import Foundation

/// Where a song starts and stops playing, as the person set it in Get Info: a song plays from `startMs` and moves on
/// at `stopMs`, on every client and every copy of the song. Flaccy Server carries it as `pref/times/<song key>`, a
/// small object every server release accepts. Mirrored in Rust as `linux/shared/src/song_times.rs`; the tests assert
/// the same cases.
public struct SongTimes: Codable, Equatable, Hashable, Sendable {

    public static let scalarPrefix = "pref/times/"

    /// The longest song a time may point into, which keeps a typo from becoming a song that never ends.
    public static let maxMs = 24 * 60 * 60 * 1000

    /// The shortest stretch a song may be cut to, so a start and a stop never leave nothing to hear.
    public static let minimumLengthMs = 1000

    public var startMs: Int
    public var stopMs: Int?

    public init(startMs: Int = 0, stopMs: Int? = nil) {
        self.startMs = startMs
        self.stopMs = stopMs
    }

    /// True when the song plays whole, which is what a song with no times of its own does.
    public var isEmpty: Bool { startMs == 0 && stopMs == nil }

    public var startSeconds: TimeInterval { TimeInterval(startMs) / 1000 }
    public var stopSeconds: TimeInterval? { stopMs.map { TimeInterval($0) / 1000 } }

    /// True when the times can be kept: inside a day, and the stop at least a second after the start.
    public var isValid: Bool {
        guard (0...Self.maxMs).contains(startMs) else { return false }
        guard let stopMs else { return true }
        return stopMs <= Self.maxMs && stopMs - startMs >= Self.minimumLengthMs
    }

    /// The times a song of `durationMs` can honour: a start past the end, or a stop at or past it, plays as if unset.
    /// A song whose length is unknown keeps both.
    public func within(durationMs: Int) -> SongTimes {
        guard durationMs > 0 else { return self }
        var times = self
        if let stop = times.stopMs, stop >= durationMs { times.stopMs = nil }
        if times.startMs >= (times.stopMs ?? durationMs) - Self.minimumLengthMs { times.startMs = 0 }
        return times
    }

    public static func scalarKey(songKey: String) -> String {
        scalarPrefix + songKey
    }

    public var json: ServerJSON {
        .object([
            "v": .int(1),
            "start": .int(Int64(startMs)),
            "stop": stopMs.map { .int(Int64($0)) } ?? .null,
        ])
    }

    /// Reads a document; nil for anything that is not a valid pair of times.
    public init?(json: ServerJSON) {
        guard case .object(let fields) = json else { return nil }
        let start = fields["start"]?.int ?? 0
        let stop: Int64?
        switch fields["stop"] {
        case nil, .null?: stop = nil
        case let value?:
            guard let ms = value.int else { return nil }
            stop = ms
        }
        guard start >= 0, start <= Int64(Self.maxMs), (stop ?? 0) >= 0, (stop ?? 0) <= Int64(Self.maxMs) else { return nil }
        let times = SongTimes(startMs: Int(start), stopMs: stop.map { Int($0) })
        guard times.isValid else { return nil }
        self = times
    }

    /// A time as Get Info shows it: `m:ss`, with tenths only when they are not zero, after a comma where the
    /// reader's language writes one.
    public static func label(ms: Int, locale: Locale = .current) -> String {
        let tenths = (ms % 1000) / 100
        let seconds = ms / 1000
        let clock = "\(seconds / 60):" + String(format: "%02d", seconds % 60)
        guard tenths > 0 else { return clock }
        return clock + (locale.decimalSeparator == "," ? "," : ".") + "\(tenths)"
    }

    /// Reads a time typed as `m:ss`, `h:mm:ss`, `ss` or any of them with a decimal fraction of a second, in the
    /// digits and signs of any keyboard; nil for anything else, and for an empty field.
    public static func parse(_ text: String) -> Int? {
        let trimmed = plainSigns(text).trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var total = 0.0
        for (index, part) in parts.enumerated() {
            let isLast = index == parts.count - 1
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && ($0.isNumber || (isLast && $0 == ".")) }),
                  part.filter({ $0 == "." }).count <= 1, part.first != ".", part.last != ".",
                  let value = Double(part)
            else { return nil }
            if index > 0, value >= 60 { return nil }
            total = total * 60 + value
        }
        let ms = Int((total * 1000).rounded())
        return ms <= maxMs ? ms : nil
    }

    /// What was typed in the signs `parse` knows: the digits of any script as 0 to 9, a comma, the Arabic decimal
    /// sign and the wide signs of a Chinese or Japanese keyboard as a point or a colon, and none of the invisible
    /// marks that only turn the direction of a text.
    private static func plainSigns(_ typed: String) -> String {
        var plain = String.UnicodeScalarView()
        for sign in typed.unicodeScalars {
            switch sign {
            case "\u{200E}", "\u{200F}", "\u{061C}":
                continue
            case ",", "\u{060C}", "\u{066B}", "\u{FF0C}", "\u{FF0E}":
                plain.append(".")
            case "\u{FF1A}":
                plain.append(":")
            default:
                guard let digit = TrackInfoRules.decimalValue(String(sign)) else {
                    plain.append(sign)
                    continue
                }
                plain.append(contentsOf: String(digit).unicodeScalars)
            }
        }
        return String(plain)
    }
}
