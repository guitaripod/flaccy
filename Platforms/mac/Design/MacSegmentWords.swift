import AppKit

extension NSSegmentedControl {

    /// Shows every segment's words whole in a place `room` points wide: without the icons beside them when those take
    /// too much, then with each segment as wide as its own words instead of all alike, and in the small size last. A
    /// control that has less room than it asks for cuts its longest words.
    func fitWords(in room: CGFloat) {
        let steps: [() -> Void] = [
            { for segment in 0..<self.segmentCount { self.setImage(nil, forSegment: segment) } },
            { self.segmentDistribution = .fillProportionally },
            {
                self.controlSize = .small
                self.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
            },
        ]
        for step in steps where fittingSize.width > room { step() }
    }
}
