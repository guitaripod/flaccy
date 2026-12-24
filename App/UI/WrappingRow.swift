import UIKit

/// Small views side by side, each at its own size and centred on its line, that go on below where a line is full.
final class WrappingRow: UIView {

    private let spacing: CGFloat
    private let lineSpacing: CGFloat
    private var height: CGFloat = 0

    init(spacing: CGFloat, lineSpacing: CGFloat? = nil) {
        self.spacing = spacing
        self.lineSpacing = lineSpacing ?? spacing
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
        var top: CGFloat = 0
        return lines(in: width).flatMap { sizes in
            let height = sizes.map(\.height).max() ?? 0
            var x: CGFloat = 0
            defer { top += height + lineSpacing }
            return sizes.map { size in
                defer { x += size.width + spacing }
                return CGRect(origin: CGPoint(x: x, y: top + ((height - size.height) / 2).rounded()), size: size)
            }
        }
    }

    /// The sizes of the views, line by line.
    private func lines(in width: CGFloat) -> [[CGSize]] {
        var lines: [[CGSize]] = []
        var end: CGFloat = 0
        for view in subviews {
            let wish = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            let size = CGSize(width: min(wish.width.rounded(.up), width), height: wish.height.rounded(.up))
            if lines.isEmpty || end + size.width > width {
                lines.append([])
                end = 0
            }
            lines[lines.count - 1].append(size)
            end += size.width + spacing
        }
        return lines
    }
}
