import AppKit

/// A title at one end of a row and its controls at the other. Where the two do not fit beside each other the controls stand
/// below the title, instead of being cut like in a stack view.
final class MacSplitRow: NSView {

    private static let gap: CGFloat = 16
    private static let rowSpacing: CGFloat = 12

    private let title: NSView
    private let controls: NSView
    private let leastTitleWidth: CGFloat?
    private var beside: [NSLayoutConstraint] = []
    private var below: [NSLayoutConstraint] = []

    /// A row for a title as wide as its words.
    convenience init(title: NSView, controls: NSView) {
        self.init(title: title, leastTitleWidth: nil, controls: controls)
    }

    /// A row for something that takes all the width the controls leave, like chips that scroll. Below `leastWidth` points it is
    /// of no use beside them and gets a row of its own, and so do the controls.
    convenience init(filling title: NSView, leastWidth: CGFloat, controls: NSView) {
        self.init(title: title, leastTitleWidth: leastWidth, controls: controls)
    }

    private init(title: NSView, leastTitleWidth: CGFloat?, controls: NSView) {
        self.title = title
        self.controls = controls
        self.leastTitleWidth = leastTitleWidth
        super.init(frame: .zero)
        for view in [title, controls] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let fills = leastTitleWidth != nil
        let titleEnd = controls.leadingAnchor.anchorWithOffset(to: title.trailingAnchor)
        beside = [
            controls.trailingAnchor.constraint(equalTo: trailingAnchor),
            controls.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            fills ? titleEnd.constraint(equalToConstant: -Self.gap) : titleEnd.constraint(lessThanOrEqualToConstant: -Self.gap),
            bottomAnchor.constraint(equalTo: title.bottomAnchor),
        ]
        below = [
            controls.leadingAnchor.constraint(equalTo: leadingAnchor),
            controls.topAnchor.constraint(equalTo: title.bottomAnchor, constant: Self.rowSpacing),
            bottomAnchor.constraint(equalTo: controls.bottomAnchor),
        ] + (fills ? [title, controls].map { $0.trailingAnchor.constraint(equalTo: trailingAnchor) } : [])
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: topAnchor),
            title.leadingAnchor.constraint(equalTo: leadingAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            controls.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
        ] + beside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Arranges the row for `width` points. `needed` is what the controls take with nothing of theirs left out, where that
    /// differs from what they show now.
    func fit(in width: CGFloat, controls needed: CGFloat? = nil) {
        let words = leastTitleWidth ?? title.fittingSize.width
        let fits = words + Self.gap + (needed ?? controls.fittingSize.width) <= width
        guard fits != beside[0].isActive else { return }
        NSLayoutConstraint.deactivate(fits ? below : beside)
        NSLayoutConstraint.activate(fits ? beside : below)
    }
}
