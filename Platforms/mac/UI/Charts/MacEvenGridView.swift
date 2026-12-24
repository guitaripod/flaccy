import AppKit

/// Views of one width that fill the grid's. A handful stands in one row where each gets the room it needs, else in rows of half
/// as many, and so on. Any number stands in rows of as many as come closest to the width each should have.
final class MacEvenGridView: NSStackView {

    private let gap: CGFloat
    private var items: [NSView] = []
    private var leastItemWidth: CGFloat = 0
    private var wantedItemWidth: CGFloat?
    private var columns = 0

    init(spacing: CGFloat) {
        gap = spacing
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        self.spacing = spacing
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ items: [NSView], leastItemWidth: CGFloat) {
        self.items = items
        self.leastItemWidth = leastItemWidth
        wantedItemWidth = nil
        columns = 0
        arrangedSubviews.forEach { $0.removeFromSuperview() }
    }

    func set(_ items: [NSView], wantedItemWidth: CGFloat) {
        set(items, leastItemWidth: wantedItemWidth * 0.8)
        self.wantedItemWidth = wantedItemWidth
    }

    /// Lays the views out for a grid `width` points wide and answers how wide each of them is.
    @discardableResult
    func fit(in width: CGFloat) -> CGFloat {
        guard !items.isEmpty, width > 0 else { return 0 }
        let fitting = fittingColumns(in: width)
        if fitting != columns { arrange(in: fitting) }
        return itemWidth(in: width, columns: fitting)
    }

    private func fittingColumns(in width: CGFloat) -> Int {
        if let wantedItemWidth {
            return TileRow(width: width, wanted: wantedItemWidth, gap: gap, least: leastItemWidth).columns
        }
        var fitting = items.count
        while fitting > 1, itemWidth(in: width, columns: fitting) < leastItemWidth { fitting = (fitting + 1) / 2 }
        return fitting
    }

    private func itemWidth(in width: CGFloat, columns: Int) -> CGFloat {
        (width - gap * CGFloat(columns - 1)) / CGFloat(columns)
    }

    private func arrange(in columns: Int) {
        self.columns = columns
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        for start in stride(from: 0, to: items.count, by: columns) {
            let filled = items[start..<min(start + columns, items.count)]
            let views = Array(filled) + (filled.count..<columns).map { _ in NSView() }
            let row = NSStackView(views: views)
            row.distribution = .fill
            row.alignment = .top
            row.spacing = gap
            addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
            keepEven(views)
        }
    }

    /// Gives a row's views one width. A stack view's own `fillEqually` yields to the width a picture asks for, so a last
    /// row with one cover in it would be all cover.
    private func keepEven(_ views: [NSView]) {
        guard let first = views.first else { return }
        for view in views.dropFirst() {
            let even = view.widthAnchor.constraint(equalTo: first.widthAnchor)
            even.priority = NSLayoutConstraint.Priority(999)
            even.isActive = true
        }
    }
}
