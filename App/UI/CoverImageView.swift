import UIKit

/// A picture exactly as large as its constraints say. A plain image view asks to be drawn at its picture's own size in
/// points and lies around a symbol's alignment rectangle, so a large cover stretched its square tile until it filled the
/// room the grid gave it, and the note of an album without a cover left a tile a little shorter than its neighbours.
final class CoverImageView: UIImageView {

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
    }

    override var alignmentRectInsets: UIEdgeInsets { .zero }
}
