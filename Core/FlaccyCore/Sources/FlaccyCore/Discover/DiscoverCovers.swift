import Foundation

extension Discover {

    /// The sizes covers are asked for in, so the same picture is fetched once for every place that shows it and Apple's
    /// servers have it ready.
    private static let coverSizes = [200, 400, 600, 1_000, 1_500]

    /// Where the cover `art` is, square and at least `pixels` wide as far as the sizes go. `nil` when the album has no
    /// cover.
    public static func cover(_ art: String, pixels: Int) -> URL? {
        let parts = art.split(separator: "/", omittingEmptySubsequences: false)
        let path: String
        switch parts.count {
        case 3 where parts[1].utf8.count >= 6:
            let id = parts[1]
            path = "\(parts[0])/v4/\(id.prefix(2))/\(id.dropFirst(2).prefix(2))/\(id.dropFirst(4).prefix(2))/\(id)/\(parts[2])"
        case 4...: path = art
        default: return nil
        }
        let size = coverSizes.first { $0 >= pixels } ?? 1_500
        return URL(string: "https://is1-ssl.mzstatic.com/image/thumb/\(path)/\(size)x\(size)bb.jpg")
    }

    /// What the cover `art` is kept under, which no other is: its own id, or the whole path of one from Apple's first years,
    /// which has none.
    public static func coverName(_ art: String) -> String {
        let parts = art.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 3 ? String(parts[1]) : parts.joined(separator: "-")
    }

    /// The part of a cover's address that is its own, which `cover` writes out again:
    /// `Music126/dd50c790-…/634904032463.png` for
    /// `https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/dd/50/c7/dd50c790-…/634904032463.png/100x100bb.jpg`. The path of an
    /// album that came to the stores in their first years is kept whole, for nothing in it is said twice:
    /// `Music/03/c5/d4/mzi.ldvrmhxt.jpg`.
    static func packedCover(_ address: String) -> String? {
        guard let start = address.range(of: "/image/thumb/")?.upperBound else { return nil }
        let parts = address[start...].split(separator: "/", omittingEmptySubsequences: false).dropLast()
        if parts.count == 7, parts[parts.startIndex + 1] == "v4", parts[parts.startIndex + 5].hasPrefix(parts.dropFirst(2).prefix(3).joined()) {
            return "\(parts[parts.startIndex])/\(parts[parts.startIndex + 5])/\(parts[parts.startIndex + 6])"
        }
        return parts.count >= 4 ? parts.joined(separator: "/") : nil
    }

    /// How a cover's colours, blurred into a wash, may stand behind words.
    public enum Wash {

        /// How light a wash is, from 0 for black to 1 for white: the grey as bright as where its lightest fifth begins. A
        /// small bright spot counts for nothing.
        public static func light(_ colours: some Sequence<(red: UInt8, green: UInt8, blue: UInt8)>) -> Double {
            let greys = colours.map { grey($0.red, $0.green, $0.blue) }.sorted()
            return greys.isEmpty ? 0 : greys[greys.count * 4 / 5]
        }

        /// The grey as bright as a colour, out of 1.
        private static func grey(_ red: UInt8, _ green: UInt8, _ blue: UInt8) -> Double {
            func linear(_ part: UInt8) -> Double { pow(Double(part) / 255, 2.2) }
            return pow(0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue), 1 / 2.2)
        }

        /// How much black has to lie over a wash that light for white words to stand out from it seven to one, and the fainter
        /// lines among them four and a half.
        public static func shade(_ light: Double) -> Double {
            1 - 0.35 / max(light, 0.35)
        }

        /// How strongly a dark page may wear a wash that light behind its top, for its words and links to stand out from it:
        /// a white cover would light it up. A light page wears a `CoverWash` instead.
        public static func strength(_ light: Double) -> Double {
            min(0.28 / max(light, 0.01), 0.6)
        }
    }
}
