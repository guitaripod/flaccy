import Foundation

extension Discover {

    /// The sizes covers are asked for in, so the same picture is fetched once for every place that shows it and Apple's
    /// servers have it ready.
    private static let coverSizes = [200, 400, 600, 1_000, 1_500]

    /// Where the cover `art` is, square and at least `pixels` wide as far as the sizes go. `nil` when the album has no
    /// cover.
    public static func cover(_ art: String, pixels: Int) -> URL? {
        let parts = art.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[1].utf8.count >= 6 else { return nil }
        let id = parts[1]
        let (a, b, c) = (id.prefix(2), id.dropFirst(2).prefix(2), id.dropFirst(4).prefix(2))
        let size = coverSizes.first { $0 >= pixels } ?? 1_500
        return URL(string: "https://is1-ssl.mzstatic.com/image/thumb/\(parts[0])/v4/\(a)/\(b)/\(c)/\(id)/\(parts[2])/\(size)x\(size)bb.jpg")
    }

    /// The part of a cover's address that is its own, which `cover` writes out again:
    /// `Music126/dd50c790-…/634904032463.png` for
    /// `https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/dd/50/c7/dd50c790-…/634904032463.png/100x100bb.jpg`.
    static func packedCover(_ address: String) -> String? {
        guard let start = address.range(of: "/image/thumb/")?.upperBound else { return nil }
        let parts = address[start...].split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 8, parts[1] == "v4", parts[5].hasPrefix(parts[2...4].joined()) else { return nil }
        return "\(parts[0])/\(parts[5])/\(parts[6])"
    }
}
