import CoreGraphics

/// The room the Albums carousel stands in, between the Library's header and the mini player, and what stands there: a
/// cover with the album's name under it, the whole of it above the player.
nonisolated struct CarouselRoom: Equatable {

    static let spacing: CGFloat = 14
    static let neighbourScale: CGFloat = 0.82
    private static let widthShare: CGFloat = 0.68
    private static let smallestSide: CGFloat = 160
    private static let largestSide: CGFloat = 420
    private static let margin: CGFloat = 12
    private static let verticalBias: CGFloat = 0.36

    private struct Page: Equatable {
        let size: CGSize
        let header: CGFloat
        let below: CGFloat
    }

    private var page: Page?
    private var height: CGFloat = 0
    private var tallest: CGFloat = 0

    /// Takes the measure of a page of `size` whose bars cover `above` and `below`, the header being `header` of what is
    /// above.
    mutating func measure(size: CGSize, header: CGFloat, above: CGFloat, below: CGFloat) {
        let measured = Page(size: size, header: header, below: below)
        height = max(size.height - above - below, 0)
        tallest = measured == page ? max(tallest, height) : height
        page = measured
    }

    /// The cover's edge: most of the width, but never taller than the name under it leaves room for. The search field
    /// takes a part of the room while it is out, and the cover keeps the edge it has without it, since narrower albums
    /// would bring another one to the middle.
    func coverSide(caption: CGFloat) -> CGFloat {
        let width = (page?.size.width ?? 0) * Self.widthShare
        return max(Self.smallestSide, min(width, tallest - caption - 2 * Self.margin, Self.largestSide)).rounded(.down)
    }

    /// How far under the header the cover begins: a little above the middle of the room.
    func topInset(caption: CGFloat) -> CGFloat {
        max(Self.margin, (height - coverSide(caption: caption) - caption) * Self.verticalBias).rounded(.down)
    }
}
