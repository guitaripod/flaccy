import Foundation

/// A playlist as something to send to someone: a readable list and an M3U
/// file, in the one wording every client uses. The picture is drawn by each
/// client with its own toolkit.
public enum PlaylistShare {

    public struct Entry: Equatable, Sendable {
        public var title: String
        public var artist: String
        public var seconds: Double
        public var path: String

        public init(title: String, artist: String, seconds: Double, path: String) {
            self.title = title
            self.artist = artist
            self.seconds = seconds
            self.path = path
        }
    }

    public static func text(name: String, entries: [Entry]) -> String {
        var lines = [name, summary(entries)]
        lines.append("")
        for (index, entry) in entries.enumerated() {
            lines.append("\(index + 1). \(entry.title) — \(entry.artist)")
        }
        return lines.joined(separator: "\n")
    }

    public static func summary(_ entries: [Entry]) -> String {
        let songs = entries.count == 1 ? "1 song" : "\(entries.count) songs"
        let seconds = entries.reduce(0) { $0 + max(0, $1.seconds) }
        guard seconds > 0 else { return songs }
        return "\(songs) · \(span(seconds))"
    }

    public static func span(_ seconds: Double) -> String {
        let (hours, minutes) = max(1, Int((seconds / 60).rounded())).quotientAndRemainder(dividingBy: 60)
        if hours == 0 { return "\(minutes) min" }
        return minutes == 0 ? "\(hours) hr" : "\(hours) hr \(minutes) min"
    }

    /// An extended M3U: the length and credit each player shows, then the path
    /// as the library stores it.
    public static func m3u(entries: [Entry]) -> String {
        var lines = ["#EXTM3U"]
        for entry in entries {
            let seconds = max(0, Int(entry.seconds.rounded()))
            lines.append("#EXTINF:\(seconds),\(entry.artist) - \(entry.title)")
            lines.append(entry.path)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A file name for the shared list that no platform refuses: the
    /// playlist's own name with the characters a file system dislikes
    /// replaced, and the extension of `kind`.
    public static func fileName(name: String, kind: String) -> String {
        let cleaned = name
            .map { character in "/:\\?%*|\"<>".contains(character) ? "-" : character }
            .reduce(into: "") { $0.append($1) }
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = cleaned.isEmpty ? "Playlist" : String(cleaned.prefix(80))
        return "\(base).\(kind)"
    }
}
