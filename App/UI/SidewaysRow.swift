import UIKit

/// A row that scrolls sideways and opens on the first thing in it. A plain scroll view opens at its left end, which in
/// Arabic is the row's end, and lays a row too short to scroll against that side as well.
///
/// The buttons in it need `titleLineBreakMode = .byTruncatingTail`: a stack holds titles that may wrap to an equal share
/// of its width, so every chip would grow to the widest one.
final class SidewaysRow: UIScrollView {

    /// How far the row has been moved from its first item, whichever end that is.
    var travelled: CGFloat { isReadFromTheRight ? reach - contentOffset.x : contentOffset.x }

    /// How much of the row lies hidden past its far end.
    var hiddenAhead: CGFloat { max(0, reach - travelled) }

    /// Called when the row and what stands in it have been given their places.
    var onLayout: (() -> Void)?

    /// The width of the row and how far it could be moved, as of the last layout.
    private var laidOut = (width: CGFloat.zero, reach: CGFloat.zero)
    private var kept: CGFloat = 0
    private var reach: CGFloat { max(0, contentSize.width - bounds.width) }
    private var isReadFromTheRight: Bool { effectiveUserInterfaceLayoutDirection == .rightToLeft }

    /// `inset` is the room kept free before the first item and after the last.
    init(_ row: UIView, inset: CGFloat = 0) {
        super.init(frame: .zero)
        showsHorizontalScrollIndicator = false
        translatesAutoresizingMaskIntoConstraints = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        let end = row.trailingAnchor.constraint(equalTo: contentLayoutGuide.trailingAnchor, constant: -inset)
        end.priority = UILayoutPriority(UILayoutPriority.defaultLow.rawValue - 1)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: contentLayoutGuide.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: contentLayoutGuide.leadingAnchor, constant: inset),
            row.trailingAnchor.constraint(lessThanOrEqualTo: contentLayoutGuide.trailingAnchor, constant: -inset),
            row.heightAnchor.constraint(equalTo: frameLayoutGuide.heightAnchor),
            contentLayoutGuide.widthAnchor.constraint(greaterThanOrEqualTo: frameLayoutGuide.widthAnchor),
            end,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func travel(to distance: CGFloat, animated: Bool) {
        setContentOffset(CGPoint(x: isReadFromTheRight ? reach - distance : distance, y: contentOffset.y), animated: animated)
    }

    /// Keeps the row as far from its first item as the reader left it when its content or its width changes, so one
    /// nobody has moved stays on the first, and a row of pages stays on its page.
    override func layoutSubviews() {
        super.layoutSubviews()
        defer { onLayout?() }
        guard isReadFromTheRight || isPagingEnabled, bounds.width > 0 else { return }
        guard laidOut != (bounds.width, reach) else {
            kept = travelled
            return
        }
        if isPagingEnabled, laidOut.width > 0 { kept = (kept / laidOut.width).rounded() * bounds.width }
        laidOut = (bounds.width, reach)
        travel(to: min(max(kept, 0), reach), animated: false)
    }
}

extension UIStackView {

    /// The item of a sideways row nearest to a point given in `space`, whichever end the row begins at. Looking for the first
    /// item that ends past the point finds the row's first one every time where it is read from the right.
    func item(nearestTo point: CGPoint, in space: UIView) -> UIView? {
        let x = convert(point, from: space).x
        return arrangedSubviews.min { $0.distance(alongRowTo: x) < $1.distance(alongRowTo: x) }
    }
}

private extension UIView {

    func distance(alongRowTo x: CGFloat) -> CGFloat {
        max(frame.minX - x, x - frame.maxX, 0)
    }
}
