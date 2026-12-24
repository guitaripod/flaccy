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

    /// `top` is what the screen itself keeps free at its top.
    init(size: CGSize, safeArea: UIEdgeInsets, top: CGFloat, isReversed: Bool, traits: UITraitCollection) {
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
        sight = max(size.height - top - Self.phoneBars, 0)
    }

    /// How wide what stands between the margins is.
    var usable: CGFloat { width - leading - trailing }

    /// How tall a shelf is under words as tall as `header`.
    func height(ofShelf kind: Discover.ShelfKind, under header: CGFloat) -> CGFloat {
        header + Self.gapUnderHeader + (kind.holdsDoors ? door : card)
    }

    /// Where the shelf at `place` of the `count` on one line stands.
    func lane(_ place: Int, of count: Int) -> Discover.Front.Lane {
        front.lane(place, of: count, width: width, leading: leading, trailing: trailing)
    }

    /// How tall today's album is: the stage's own height on a big window, a card that lies on a middling one and one that
    /// stands on a phone.
    func todayHeight(traits: UITraitCollection) -> CGFloat {
        if front.hasStage { return front.stageHeight }
        if front.lies { return DiscoverTodayView.lyingHeight(width: usable, lines: front.lines, traits: traits) }
        return DiscoverTodayView.standingHeight(width: usable, room: sight, traits: traits)
    }
}
