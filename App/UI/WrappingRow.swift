import UIKit

/// Small views side by side, each at its own size, that go on below where a line is full.
final class WrappingRow: UIView {

    private let spacing: CGFloat
    private var height: CGFloat = 0

    init(spacing: CGFloat) {
        self.spacing = spacing
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ views: [UIView]) {
        subviews.forEach { $0.removeFromSuperview() }
        views.forEach(addSubview)
        setNeedsLayout()
    }

    /// Only as high as its last layout: whoever measures the row lays it out at the width it will have first.
    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let frames = frames(in: bounds.width)
        let startsAtTheRight = effectiveUserInterfaceLayoutDirection == .rightToLeft
        for (view, frame) in zip(subviews, frames) {
            view.frame = startsAtTheRight ? frame.offsetBy(dx: bounds.width - frame.maxX - frame.minX, dy: 0) : frame
        }
        let needed = frames.map(\.maxY).max() ?? 0
        guard needed != height else { return }
        height = needed
        invalidateIntrinsicContentSize()
    }

    private func frames(in width: CGFloat) -> [CGRect] {
        var origin = CGPoint.zero
        var lineHeight: CGFloat = 0
        return subviews.map { view in
            let wish = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            let size = CGSize(width: min(wish.width.rounded(.up), width), height: wish.height.rounded(.up))
            if origin.x > 0, origin.x + size.width > width {
                origin = CGPoint(x: 0, y: origin.y + lineHeight + spacing)
                lineHeight = 0
            }
            defer {
                origin.x += size.width + spacing
                lineHeight = max(lineHeight, size.height)
            }
            return CGRect(origin: origin, size: size)
        }
    }
}
