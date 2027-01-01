import Foundation

/// Where the lines of a song stand in the floating picture, in its pixels: one under another, moving up so that the line being
/// sung stays a little above the middle and the next ones can be read before they are due. The picture is always as wide, and as
/// high as the shape of its window asks. Mirrored in Rust as `linux/shared/src/lyrics/floating.rs`.
public struct FloatingLyricsLayout: Equatable, Sendable {

    public static let width: Double = 1280
    /// The height of a picture with the shape of a video.
    public static let videoHeight: Double = 720
    public static let side: Double = 64
    public static let gap: Double = 34
    /// Where the middle of the line being sung goes, as a share of the height.
    public static let eye: Double = 0.4
    /// The sizes the words are tried in, largest first.
    public static let sizes: [Double] = [84, 72, 60, 50]

    public let height: Double
    public let tops: [Double]
    public let heights: [Double]

    public init(heights: [Double], height: Double = videoHeight) {
        self.height = height
        self.heights = heights
        var top: Double = 0
        tops = heights.map { height in
            defer { top += height + Self.gap }
            return top
        }
    }

    /// The least room between the sung line and the top.
    public static func edge(height: Double) -> Double { min(52, height * 0.0725) }

    /// The most of the picture one line may take before it is set smaller.
    public static func tallest(height: Double) -> Double { height * (height < 400 ? 0.85 : 0.62) }

    private var edge: Double { Self.edge(height: height) }

    /// How far the lines have moved up while `index` is sung. A line too tall for its place keeps its beginning in the picture.
    public func offset(singing index: Int) -> Double {
        guard tops.indices.contains(index) else { return -edge }
        let eye = height < 400 ? 0.5 : Self.eye
        return min(tops[index] + heights[index] / 2 - height * eye, tops[index] - edge)
    }

    /// The lines that reach into the picture at `offset`.
    public func visible(at offset: Double) -> Range<Int> {
        let first = tops.indices.first { tops[$0] + heights[$0] > offset } ?? tops.count
        let end = tops.indices.first { $0 >= first && tops[$0] >= offset + height } ?? tops.count
        return first..<max(first, end)
    }

    /// How strongly a line shows: lines already sung step back at once, and a line being cut off by an edge fades toward it.
    public func strength(of index: Int, sung: Set<Int>, primary: Int, at offset: Double) -> Double {
        let base: Double = sung.contains(index) ? 1 : index < primary ? 0.22 : 0.5
        guard !sung.contains(index) else { return base }
        if offset > tops[index] { return base * max(0, 1 - (offset - tops[index]) / 30) }
        let cut = tops[index] + heights[index] - offset - height
        guard cut > 0 else { return base }
        return base * max(0, 1 - cut / max(heights[index] * 0.35, 1))
    }

    /// Starts fast and comes to rest, from 0 to 1.
    public static func eased(_ share: Double) -> Double {
        let left = 1 - min(max(share, 0), 1)
        return 1 - left * left * left
    }
}
