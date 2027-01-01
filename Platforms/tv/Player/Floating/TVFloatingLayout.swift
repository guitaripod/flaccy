import Foundation

/// Where the lines of a song stand in the floating picture, in its pixels: one under another, moving up so that the line being
/// sung stays a little above the middle and the next ones can be read before they are due.
nonisolated struct TVFloatingLayout: Equatable, Sendable {

    static let size = CGSize(width: 1280, height: 720)
    static let side: CGFloat = 64
    static let edge: CGFloat = 52
    static let gap: CGFloat = 34
    /// Where the middle of the line being sung goes, as a share of the height.
    static let eye: CGFloat = 0.4

    let tops: [CGFloat]
    let heights: [CGFloat]

    init(heights: [CGFloat]) {
        self.heights = heights
        var top: CGFloat = 0
        tops = heights.map { height in
            defer { top += height + Self.gap }
            return top
        }
    }

    /// How far the lines have moved up while `index` is sung. A line too tall for its place keeps its beginning in the picture.
    func offset(singing index: Int) -> CGFloat {
        guard tops.indices.contains(index) else { return -Self.edge }
        let centred = tops[index] + heights[index] / 2 - Self.size.height * Self.eye
        return min(centred, tops[index] - Self.edge)
    }

    /// The lines that reach into the picture at `offset`.
    func visible(at offset: CGFloat) -> Range<Int> {
        let first = tops.indices.first { tops[$0] + heights[$0] > offset } ?? tops.count
        let end = tops.indices.first { $0 >= first && tops[$0] >= offset + Self.size.height } ?? tops.count
        return first..<max(first, end)
    }

    /// How strongly a line shows: lines already sung step back at once, and a line being cut off by an edge fades toward it.
    func strength(of index: Int, sung: Set<Int>, primary: Int, at offset: CGFloat) -> CGFloat {
        let base: CGFloat = sung.contains(index) ? 1 : index < primary ? 0.22 : 0.5
        guard !sung.contains(index) else { return base }
        if offset > tops[index] { return base * max(0, 1 - (offset - tops[index]) / 30) }
        let cut = tops[index] + heights[index] - offset - Self.size.height
        guard cut > 0 else { return base }
        return base * max(0, 1 - cut / max(heights[index] * 0.35, 1))
    }

    /// Starts fast and comes to rest, from 0 to 1.
    static func eased(_ share: Double) -> Double {
        let left = 1 - min(max(share, 0), 1)
        return 1 - left * left * left
    }
}
