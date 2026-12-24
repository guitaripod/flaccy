import FlaccyCore
import UIKit

extension Discover.ShelfKind {
    /// Whether it leads on to other walls and holds no albums of its own.
    var holdsDoors: Bool { self == .prizes || self == .decades }
}

/// How big everything on Discover's page is in the room it has. `Discover.Front` decides what stands where; this adds the
/// safe area and the person's text size, so every height is known before anything is drawn.
struct DiscoverMetrics: Equatable {

    let front: Discover.Front
    /// The iPhone Duo's fold where it runs down a page on its own, from the page's leading edge.
    let fold: ClosedRange<CGFloat>?
    /// What is left free on both sides, the safe area included.
    let leading: CGFloat
    let trailing: CGFloat
    /// The whole width of the page.
    let width: CGFloat
    /// How wide a cover is on a shelf: wider for bigger text, so its words keep their room.
    let cover: CGFloat
    /// What is left between two covers of a shelf.
    let between: CGFloat
    let card: CGFloat
    /// How tall the words over a shelf are when none of them has to go on in another line.
    let header: CGFloat
    let door: CGFloat
    /// How much of the page is in sight at first on a phone, between the large title and the player.
    let sight: CGFloat

    /// What the bars over and under a page take on an iPad, a large title counted whether or not it is folded away, so a
    /// scroll never lays the page out anew.
    static let bars: CGFloat = 200
    /// What the bars of a phone take without its own safe area: the large title, the tabs, the player and a little air.
    private static let phoneBars: CGFloat = 244
    static let gapUnderHeader: CGFloat = 12
    static let gapBetweenCards: CGFloat = 14
    static let pad: CGFloat = 18
    /// Where an iPad's large title stands, which the page lines up with.
    private static let widestMargin: CGFloat = 20
    /// Under how much height between its bars a page is a phone's on its side, and how wide it is at least for today's album
    /// to lie across it.
    private static let low: CGFloat = 290
    private static let leastLying: CGFloat = 480

    /// `top` is what the screen itself keeps free at its top.
    init(size: CGSize, safeArea: UIEdgeInsets, top: CGFloat, fold: ClosedRange<CGFloat>?, isReversed: Bool, traits: UITraitCollection) {
        let content = max(size.width - safeArea.left - safeArea.right, 0)
        front = Self.front(width: content, height: max(size.height - Self.bars, 0))
        width = size.width
        self.fold = fold
        let margin = min(front.margin, Self.widestMargin)
        leading = margin + (isReversed ? safeArea.right : safeArea.left)
        trailing = margin + (isReversed ? safeArea.left : safeArea.right)
        let grown = Self.growth(traits)
        let shelf = front.shelf(between: Self.gapBetweenCards, margin: margin)
        cover = (shelf.cover * grown).rounded()
        between = grown > 1 ? Self.gapBetweenCards : shelf.gap
        card = DiscoverCardView.height(side: cover, traits: traits)
        header = DiscoverShelfHeader.height(traits)
        door = cover + DiscoverDoorCell.wordsHeight(traits)
        sight = max(size.height - top - Self.phoneBars, 0)
    }

    /// How much wider a cover on a shelf is for bigger text, so that the words under it keep their room.
    private static func growth(_ traits: UITraitCollection) -> CGFloat {
        min(max(UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: 1, compatibleWith: traits), 1), 1.45)
    }

    /// How wide a cover is on a shelf that stands on a page of something else: an album's or an artist's.
    static func coverElsewhere(_ traits: UITraitCollection) -> CGFloat {
        (148 * growth(traits)).rounded()
    }

    /// The board's front page. On a phone's side, where a standing card would fill the screen before it says its own name,
    /// today's album lies without its story, so it is in sight whole.
    private static func front(width: CGFloat, height: CGFloat) -> Discover.Front {
        var front = Discover.Front(width: width, height: height)
        if height < low, width >= leastLying { (front.lies, front.lines) = (true, 0) }
        return front
    }

    /// How wide what stands between the margins is.
    var usable: CGFloat { width - leading - trailing }

    /// Where the fold runs down today's album, from its leading edge.
    var foldAcrossToday: ClosedRange<CGFloat>? {
        guard front.lies, !front.hasStage, let fold else { return nil }
        return DiscoverTodayView.meets(fold.lowerBound - leading...fold.upperBound - leading, in: usable)
    }

    /// How tall a shelf is under words as tall as `header`.
    func height(ofShelf kind: Discover.ShelfKind, under header: CGFloat) -> CGFloat {
        header + Self.gapUnderHeader + (kind.holdsDoors ? door : card)
    }

    /// Where the shelf at `place` of the `count` on one line stands.
    func lane(_ place: Int, of count: Int) -> Discover.Front.Lane {
        front.lane(place, of: count, width: width, leading: leading, trailing: trailing)
    }

    /// How tall today's album is, `name` being its own: the stage's height on a big window, a card that lies on a middling one
    /// and one that stands on a phone.
    func todayHeight(of name: String, traits: UITraitCollection) -> CGFloat {
        if front.hasStage { return front.stageHeight }
        if foldAcrossToday != nil { return DiscoverTodayView.openHeight(traits: traits) }
        if front.lies { return DiscoverTodayView.lyingHeight(width: usable, lines: front.lines, name: name, traits: traits) }
        return DiscoverTodayView.standingHeight(width: usable, room: sight, traits: traits)
    }
}

extension NSCollectionLayoutDimension {

    /// The height of a line of albums: `height`, which is known before anything is drawn, and at the accessibility text
    /// sizes, where a name may take a second line, as tall as its names turn out.
    static func albums(_ height: CGFloat, for traits: UITraitCollection) -> NSCollectionLayoutDimension {
        traits.preferredContentSizeCategory.isAccessibilityCategory ? .estimated(height) : .absolute(height)
    }
}
