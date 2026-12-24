import FlaccyCore
import UIKit

/// How big everything on Discover's page is in the room it has. `Discover.Front` decides what stands where; this adds the
/// safe area and the person's text size, so every height is known before anything is drawn.
struct DiscoverMetrics: Equatable {

    let front: Discover.Front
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
    let header: CGFloat
    let door: CGFloat

    /// What the bars over and under a page take on an iPad, a large title counted whether or not it is folded away, so a
    /// scroll never lays the page out anew.
    static let bars: CGFloat = 200
    static let gapUnderHeader: CGFloat = 12
    static let gapBetweenCards: CGFloat = 14
    static let pad: CGFloat = 18
    /// Where an iPad's large title stands, which the page lines up with.
    private static let widestMargin: CGFloat = 20

    init(size: CGSize, safeArea: UIEdgeInsets, isReversed: Bool, traits: UITraitCollection) {
        let content = max(size.width - safeArea.left - safeArea.right, 0)
        front = Discover.Front(width: content, height: max(size.height - Self.bars, 0))
        width = size.width
        let margin = min(front.margin, Self.widestMargin)
        leading = margin + (isReversed ? safeArea.right : safeArea.left)
        trailing = margin + (isReversed ? safeArea.left : safeArea.right)
        let grown = min(max(UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: 1, compatibleWith: traits), 1), 1.45)
        let shelf = front.shelf(between: Self.gapBetweenCards, margin: margin)
        cover = (shelf.cover * grown).rounded()
        between = grown > 1 ? Self.gapBetweenCards : shelf.gap
        card = DiscoverCardView.height(side: cover, traits: traits)
        header = DiscoverShelfHeader.height(traits)
        door = cover + DiscoverDoorCell.wordsHeight(traits)
    }

    /// How wide what stands between the margins is.
    var usable: CGFloat { width - leading - trailing }

    func height(ofShelf kind: Discover.ShelfKind) -> CGFloat {
        header + Self.gapUnderHeader + (kind == .prizes || kind == .decades ? door : card)
    }

    /// Where the shelf at `place` of the `count` on one line stands.
    func lane(_ place: Int, of count: Int) -> Discover.Front.Lane {
        front.lane(place, of: count, width: width, leading: leading, trailing: trailing)
    }

    /// How tall today's album is: the stage's own height on a big window, a card that lies on a middling one and one that
    /// stands on a phone.
    func todayHeight(traits: UITraitCollection) -> CGFloat {
        if front.hasStage { return front.stageHeight }
        return front.lies ? 300 : DiscoverTodayView.standingHeight(width: usable, traits: traits)
    }
}
