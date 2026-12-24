import FlaccyCore
import UIKit

/// The streak calendar of the listening history: seven rows of weekdays by as many of the newest weeks as fit the width, each day
/// tinted by its plays and the months named above. Purely drawn, so it costs nothing to animate around and honors Reduce Motion by
/// never animating at all.
final class HeatmapView: UIView {

    private static let daySide: CGFloat = 15
    private static let daysHeight: CGFloat = 7 * daySide + 6 * 3
    private static let monthsGap: CGFloat = 4
    private static let outsidePeriodAlpha: CGFloat = 0.35

    private var counts: [Date: Int] = [:]
    private var tint: UIColor = .systemGreen
    private var dimBefore: Date?
    private var dataVersion = 0
    private var renderedKey = 0

    private var monthFont: UIFont {
        .scaled(.caption2, size: 10, weight: .semibold)
    }

    private var monthsHeight: CGFloat {
        (monthFont.lineHeight + Self.monthsGap).rounded(.up)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityTraits = .image
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self, UITraitPreferredContentSizeCategory.self, ThemeEpochTrait.self]) { (view: HeatmapView, _) in
            view.invalidateIntrinsicContentSize()
            view.setNeedsLayout()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: monthsHeight + Self.daysHeight)
    }

    /// `dimBefore` is where the period shown begins. The days before it keep their tint at a fraction of its strength, so that a week
    /// is seen as part of the months around it.
    func configure(counts: [Date: Int], tint: UIColor, dimBefore: Date?) {
        self.counts = counts
        self.tint = tint
        self.dimBefore = dimBefore.map { Calendar.current.startOfDay(for: $0) }
        dataVersion += 1
        let active = counts.values.filter { $0 > 0 }.count
        accessibilityLabel = String(localized: "Listening heatmap, \(active) active days")
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        renderIfNeeded()
    }

    /// Renders the grid into a cached bitmap exactly once per data/size change so
    /// the surrounding collection view never re-runs the per-cell drawing.
    private func renderIfNeeded() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        var hasher = Hasher()
        hasher.combine(dataVersion)
        hasher.combine(Int(bounds.width.rounded()))
        hasher.combine(Int(bounds.height.rounded()))
        hasher.combine(traitCollection.userInterfaceStyle.rawValue)
        hasher.combine(traitCollection.preferredContentSizeCategory)
        let key = hasher.finalize()
        guard key != renderedKey else { return }
        renderedKey = key

        let bounds = self.bounds
        let format = UIGraphicsImageRendererFormat.preferred()
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            self.drawContent(in: bounds)
        }
        layer.contents = image.cgImage
        layer.contentsScale = image.scale
    }

    private func drawContent(in rect: CGRect) {
        guard let grid = StreakCalendar(
            width: rect.width, cells: Self.daySide...Self.daySide, earliest: counts.keys.min(),
            leastWeeks: LastFMStatsService.calendarHeatmapWeeks, now: Date(), calendar: .current
        ) else { return }
        drawMonths(of: grid)
        let highest = max(counts.values.max() ?? 0, 1)
        for week in 0..<grid.weeks {
            for weekday in 0..<StreakCalendar.daysInWeek {
                guard let day = grid.day(week: week, weekday: weekday) else { continue }
                let square = CGRect(
                    x: CGFloat(week) * grid.weekStep, y: monthsHeight + CGFloat(weekday) * grid.dayStep, width: grid.cell, height: grid.cell
                )
                color(for: day, highest: highest).setFill()
                UIBezierPath(roundedRect: square, cornerRadius: grid.cell * 0.28).fill()
            }
        }
    }

    private func drawMonths(of grid: StreakCalendar) {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMM")
        let attributes: [NSAttributedString.Key: Any] = [
            .font: monthFont, .foregroundColor: UIColor.white.withAlphaComponent(0.45),
        ]
        let name = { (day: Date) in formatter.string(from: day) as NSString }
        for month in grid.months(measure: { name($0).size(withAttributes: attributes).width }) {
            name(month.day).draw(at: CGPoint(x: month.x, y: 0), withAttributes: attributes)
        }
    }

    private func color(for day: Date, highest: Int) -> UIColor {
        guard let count = counts[day], count > 0 else { return UIColor.white.withAlphaComponent(0.06) }
        let strength = 0.25 + 0.65 * min(1, CGFloat(count) / CGFloat(highest))
        let isOutside = dimBefore.map { day < $0 } ?? false
        return tint.withAlphaComponent(isOutside ? strength * Self.outsidePeriodAlpha : strength)
    }
}
