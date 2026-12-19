import Foundation

/// A listener's chart as a flaccy.link page: the whole chart rides in the
/// address, so the page needs no storage, opens offline-made links and is the
/// same address for the same chart on every client. Mirrors
/// `linux/shared/src/chart_share.rs` and `decodeChart` in `services/flaccy-link`.
///
/// The code is base64url, without padding, of the UTF-8 text
/// `1<kind><span>` followed by one `\n<title>\t<artist>\t<plays>` per entry.
public enum ChartShareLink {

    public enum Kind: String, Sendable, CaseIterable {
        case artists = "a"
        case albums = "l"
        case tracks = "t"
    }

    public enum Span: String, Sendable, CaseIterable {
        case week = "w"
        case month = "m"
        case threeMonths = "q"
        case sixMonths = "h"
        case year = "y"
        case allTime = "o"
    }

    public struct Entry: Equatable, Sendable {
        public var title: String
        public var artist: String
        public var plays: Int

        public init(title: String, artist: String = "", plays: Int) {
            self.title = title
            self.artist = artist
            self.plays = plays
        }
    }

    public struct Chart: Equatable, Sendable {
        public var kind: Kind
        public var span: Span
        public var entries: [Entry]

        public init(kind: Kind, span: Span, entries: [Entry]) {
            self.kind = kind
            self.span = span
            self.entries = entries
        }
    }

    public static let host = "flaccy.midgarcorp.cc"
    public static let maxEntries = 10
    public static let maxFieldLength = 64
    public static let maxPlays = 9_999_999

    /// The page address for `chart`, or nothing when it has no entry to show.
    public static func url(for chart: Chart) -> URL? {
        guard let code = code(for: chart) else { return nil }
        return URL(string: "https://\(host)/c/\(code)")
    }

    public static func code(for chart: Chart) -> String? {
        let lines = chart.entries.lazy
            .map { (title: field($0.title), artist: chart.kind == .artists ? "" : field($0.artist), plays: min(max($0.plays, 0), maxPlays)) }
            .filter { !$0.title.isEmpty }
            .prefix(maxEntries)
            .map { "\($0.title)\t\($0.artist)\t\($0.plays)" }
        guard !lines.isEmpty else { return nil }
        let text = (["1" + chart.kind.rawValue + chart.span.rawValue] + lines).joined(separator: "\n")
        return Data(text.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func chart(fromCode code: String) -> Chart? {
        guard !code.isEmpty, code.count <= 2048,
              code.utf8.allSatisfy(isCodeByte)
        else { return nil }
        var base64 = code.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64), let text = String(data: data, encoding: .utf8) else { return nil }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let header = Array(lines.removeFirst().unicodeScalars)
        guard header.count == 3, header[0] == "1",
              let kind = Kind(rawValue: String(header[1])), let span = Span(rawValue: String(header[2])),
              (1...maxEntries).contains(lines.count)
        else { return nil }
        var entries: [Entry] = []
        for line in lines {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3, let plays = Int(parts[2]), (0...maxPlays).contains(plays),
                  !parts[0].isEmpty, parts[0].unicodeScalars.count <= maxFieldLength,
                  parts[1].unicodeScalars.count <= maxFieldLength
            else { return nil }
            entries.append(Entry(title: parts[0], artist: parts[1], plays: plays))
        }
        return Chart(kind: kind, span: span, entries: entries)
    }

    private static func isCodeByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
             UInt8(ascii: "-"), UInt8(ascii: "_"):
            true
        default:
            false
        }
    }

    /// One field as it travels: line breaks and tabs become spaces, the ends are
    /// trimmed and anything past `maxFieldLength` scalars is cut.
    static func field(_ raw: String) -> String {
        let flattened = String(String.UnicodeScalarView(raw.unicodeScalars.map { scalar in
            scalar == "\t" || scalar == "\n" || scalar == "\r" ? " " : scalar
        }))
        let scalars = Array(flattened.unicodeScalars)
        var start = 0
        var end = scalars.count
        while start < end, scalars[start].properties.isWhitespace { start += 1 }
        while end > start, scalars[end - 1].properties.isWhitespace { end -= 1 }
        let kept = scalars[start..<min(end, start + maxFieldLength)]
        var trimmedEnd = kept.endIndex
        while trimmedEnd > kept.startIndex, scalars[trimmedEnd - 1].properties.isWhitespace { trimmedEnd -= 1 }
        return String(String.UnicodeScalarView(scalars[kept.startIndex..<trimmedEnd]))
    }
}
