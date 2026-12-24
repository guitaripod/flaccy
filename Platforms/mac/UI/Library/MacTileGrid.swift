import AppKit
import FlaccyCore

/// The tiles of a page of the library, laid out so that every row is filled from one margin to the other.
struct MacTileGrid {

    static let sideMargin: CGFloat = 28

    /// The width a tile should have; the width it gets comes from how many of them share the row.
    var wanted: CGFloat
    var gap: CGFloat
    var rowGap: CGFloat
    /// What a tile is taller than its picture: the words under it.
    var caption: CGFloat

    private static let least: CGFloat = 120

    /// Lays the tiles out for the width the page has now. The row a person is looking at stays where it is.
    @MainActor
    func fit(_ layout: NSCollectionViewFlowLayout, of collectionView: NSCollectionView) {
        guard let clip = collectionView.enclosingScrollView?.contentView, clip.bounds.width > Self.sideMargin * 2 else { return }
        let row = TileRow(width: clip.bounds.width - Self.sideMargin * 2, wanted: wanted, gap: gap, least: Self.least)
        let size = NSSize(width: row.side, height: row.side + caption)
        let insets = NSEdgeInsets(top: 16, left: Self.sideMargin, bottom: 24, right: Self.sideMargin + row.leftover)
        guard layout.itemSize != size || layout.sectionInset.right != insets.right || layout.minimumInteritemSpacing != gap else { return }
        collectionView.keepingItsPlace {
            layout.minimumInteritemSpacing = gap
            layout.minimumLineSpacing = rowGap
            layout.sectionInset = insets
            layout.itemSize = size
            layout.invalidateLayout()
        }
    }
}

extension NSCollectionView {

    /// Makes a change that gives every row another height and brings the first row in view back to where it was. Without that a
    /// person far down a long library is carried away from it while they resize the window.
    func keepingItsPlace(_ change: () -> Void) {
        guard let scrollView = enclosingScrollView, let anchor = firstItem(below: scrollView.contentView.bounds.minY + scrollView.contentInsets.top) else {
            change()
            return
        }
        change()
        layoutSubtreeIfNeeded()
        guard let frame = layoutAttributesForItem(at: anchor.path)?.frame else { return }
        let clip = scrollView.contentView
        let top = frame.minY + anchor.share * frame.height - scrollView.contentInsets.top
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: top))
        scrollView.reflectScrolledClipView(clip)
    }

    /// The first item that reaches below `top`, and how much of its height lies above. Nil at the very start of the page, which
    /// stays the start.
    private func firstItem(below top: CGFloat) -> (path: IndexPath, share: CGFloat)? {
        guard top > 1 else { return nil }
        let frames = indexPathsForVisibleItems().compactMap { path in
            layoutAttributesForItem(at: path).map { (path: path, frame: $0.frame) }
        }
        let first = frames.filter { $0.frame.maxY > top }.min { ($0.frame.minY, $0.path) < ($1.frame.minY, $1.path) }
        return first.map { ($0.path, max(top - $0.frame.minY, 0) / max($0.frame.height, 1)) }
    }
}
