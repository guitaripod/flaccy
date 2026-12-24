import FlaccyCore
import UIKit

/// Covers held like a hand of cards: three close together where they stand beside words, five spread out where they have a
/// line of their own.
final class DiscoverCoverFan: UIView {

    /// Fewer than these are no hand.
    static let fewest = 3
    private static let side: CGFloat = 84
    /// What a cover needs around it to lean.
    private static let slack: CGFloat = 10

    private let covers = (0..<5).map { _ in DiscoverCoverView(radius: 8) }
    private var count = fewest
    private var isSpread = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        for cover in covers.reversed() { addSubview(cover) }
        setContentHuggingPriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// How far each cover stands from the one before it where there is room.
    private var step: CGFloat { isSpread ? Self.side * 0.75 : 24 }

    override var intrinsicContentSize: CGSize {
        CGSize(width: Self.side + step * CGFloat(count - 1) + 2 * Self.slack, height: Self.side + 2 * Self.slack)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let isMirrored = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let step = min(step, (bounds.width - Self.side - 2 * Self.slack) / CGFloat(max(count - 1, 1)))
        for (place, cover) in covers.enumerated() where !cover.isHidden {
            let fromMiddle = CGFloat(place) - CGFloat(count - 1) / 2
            let x = Self.slack + Self.side / 2 + CGFloat(place) * step
            cover.bounds = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
            cover.center = CGPoint(x: isMirrored ? bounds.width - x : x, y: Self.slack + Self.side / 2 + fromMiddle * fromMiddle * 2)
            cover.transform = CGAffineTransform(rotationAngle: fromMiddle * (isSpread ? 0.05 : 0.12) * (isMirrored ? -1 : 1))
        }
    }

    /// Shows as many of `albums` as the hand holds, or nothing where they are too few for one.
    func show(_ albums: [Discover.Album], isSpread: Bool) {
        self.isSpread = isSpread
        count = min(albums.count, isSpread ? covers.count : Self.fewest)
        isHidden = count < Self.fewest
        for (place, cover) in covers.enumerated() {
            cover.isHidden = place >= count
            if place < count { cover.show(albums[place], side: Self.side) }
        }
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }
}
