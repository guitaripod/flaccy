import UIKit

/// A segmented control that shows its titles whole. A plain one gives every segment the same width and cuts a title that
/// needs more than its share ("Плейл…"). Here the segments are equal while every title fits, take what each title needs
/// once one does not, and only where all of them together are still too wide are the titles drawn smaller. The control
/// never grows taller with its text either, so at the accessibility text sizes they stay as large as its height allows.
/// A title is measured in the worn theme's face, which it is drawn in, and fitted again when the theme changes.
class FittingSegmentedControl: UISegmentedControl {

    private struct Situation: Equatable {
        let size: CGSize
        let titles: [String]
        let faces: ThemeTypography.Faces
    }

    /// What a title keeps free at either side of it: the four points where the system starts to cut it, and what a segment
    /// may lose by standing on whole points.
    private static let sideInset: CGFloat = 4.5
    private static let topInset: CGFloat = 3
    private static let smallestTitleSize: CGFloat = 9

    private final var attributesAskedFor: [UInt: [NSAttributedString.Key: Any]] = [:]
    private final var fittedTo: Situation?
    private final var widthAskedFor: CGFloat?

    /// The width of equal segments with full-size titles, however the control is drawn now: one that was squeezed once
    /// would otherwise ask for no more than it was given, and never grow back.
    override var intrinsicContentSize: CGSize {
        let drawn = super.intrinsicContentSize
        return CGSize(width: widthAskedFor ?? drawn.width, height: drawn.height)
    }

    override func setTitleTextAttributes(_ attributes: [NSAttributedString.Key: Any]?, for state: UIControl.State) {
        super.setTitleTextAttributes(attributes, for: state)
        attributesAskedFor[state.rawValue] = attributes
        fittedTo = nil
        setNeedsLayout()
    }

    override func layoutSubviews() {
        fitTitles()
        super.layoutSubviews()
    }

    private func fitTitles() {
        let titles = (0..<numberOfSegments).compactMap { titleForSegment(at: $0) }
        let situation = Situation(size: bounds.size, titles: titles, faces: ThemeTypography.current)
        guard situation != fittedTo, bounds.width > 0, !titles.isEmpty, titles.count == numberOfSegments else { return }
        fittedTo = situation
        let count = CGFloat(titles.count)
        let height = [UIControl.State.normal, .selected].map { ThemeTypography.drawn(font(for: $0)).lineHeight }.max() ?? 0
        var scale = min(1, (bounds.height - 2 * Self.topInset) / height)
        var widths = widths(of: titles, at: scale)
        if widths.allSatisfy({ $0 + 2 * Self.sideInset <= bounds.width / count }) { return draw(titlesAt: scale, widths: nil) }
        let room = bounds.width - 2 * Self.sideInset * count
        while widths.reduce(0, +) > room, scale > smallestScale {
            scale = max(scale * min(room / widths.reduce(0, +), 0.99), smallestScale)
            widths = self.widths(of: titles, at: scale)
        }
        let spare = (bounds.width - widths.reduce(0, +)) / count
        draw(titlesAt: scale, widths: widths.map { max($0 + spare, 0) })
    }

    private var smallestScale: CGFloat {
        min(1, Self.smallestTitleSize / font(for: .normal).pointSize)
    }

    /// Puts the titles and segments in place, and first of all back to what was asked for, which tells the width the
    /// control would like to have.
    private func draw(titlesAt scale: CGFloat, widths: [CGFloat]?) {
        for state in [UIControl.State.normal, .selected] {
            super.setTitleTextAttributes(attributesAskedFor[state.rawValue], for: state)
        }
        for index in 0..<numberOfSegments { setWidth(0, forSegmentAt: index) }
        let own = widths == nil && scale == 1 ? nil : super.intrinsicContentSize.width
        if own != widthAskedFor {
            widthAskedFor = own
            invalidateIntrinsicContentSize()
        }
        for (index, width) in (widths ?? []).enumerated() { setWidth(width, forSegmentAt: index) }
        guard scale < 1 else { return }
        for state in [UIControl.State.normal, .selected] {
            super.setTitleTextAttributes(attributes(for: state, at: scale), for: state)
        }
    }

    /// How wide each title is, selected or not, whichever is more. Measured anew at every size, since a small font is set
    /// wider for its size than a large one.
    private func widths(of titles: [String], at scale: CGFloat) -> [CGFloat] {
        let looks = [UIControl.State.normal, .selected].map { state in
            attributes(for: state, at: scale).mapValues { ($0 as? UIFont).map(ThemeTypography.drawn) ?? $0 }
        }
        return titles.map { title in
            looks.map { NSAttributedString(string: title, attributes: $0).size().width.rounded(.up) }.max() ?? 0
        }
    }

    private func attributes(for state: UIControl.State, at scale: CGFloat) -> [NSAttributedString.Key: Any] {
        let full = font(for: state)
        var attributes = attributesAskedFor[state.rawValue] ?? [:]
        attributes[.font] = full.withSize(full.pointSize * scale)
        return attributes
    }

    /// The font asked for, or the system's own for the state.
    private func font(for state: UIControl.State) -> UIFont {
        attributesAskedFor[state.rawValue]?[.font] as? UIFont
            ?? .systemFont(ofSize: 13, weight: state == .selected ? .medium : .regular)
    }
}
