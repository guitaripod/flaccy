import AppKit
import FlaccyCore

/// 24-hour radial listening clock ported from the iOS drawing math, upgraded
/// with hover tooltips reporting each hour's play count.
final class MacListeningClockView: NSView {

    private var buckets = [Int](repeating: 0, count: 24)
    private var tint: NSColor = .systemIndigo
    private var tooltipOwners: [NSString] = []

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 220) }

    func configure(buckets: [Int], tint: NSColor) {
        self.buckets = buckets.count == 24 ? buckets : [Int](repeating: 0, count: 24)
        self.tint = tint
        needsDisplay = true
        rebuildTooltips()
        setAccessibilityRole(.image)
        setAccessibilityLabel(PlaysCopy.clock(self.buckets))
    }

    override func layout() {
        super.layout()
        needsDisplay = true
        rebuildTooltips()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let rect = bounds
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2 - 6
        let inner = outer * 0.42
        let maxCount = max(buckets.max() ?? 0, 1)

        let trackColor = MacColors.fill(0.08)
        for hour in 0..<24 {
            let angle = drawAngle(hour: hour)
            let fraction = CGFloat(buckets[hour]) / CGFloat(maxCount)
            let tipRadius = inner + (outer - inner) * fraction

            let start = CGPoint(x: center.x + cos(angle) * inner, y: center.y + sin(angle) * inner)
            let trackEnd = CGPoint(x: center.x + cos(angle) * outer, y: center.y + sin(angle) * outer)
            drawSpoke(ctx, from: start, to: trackEnd, color: trackColor, width: 3)

            if buckets[hour] > 0 {
                let end = CGPoint(x: center.x + cos(angle) * tipRadius, y: center.y + sin(angle) * tipRadius)
                let color = tint.withAlphaComponent(0.45 + 0.55 * fraction)
                drawSpoke(ctx, from: start, to: end, color: color, width: 5)
            }
        }
        drawCenter(center: center, radius: inner - 6)
    }

    /// AppKit's default coordinate space is y-up, so noon must point at +π/2
    /// where the iOS port used −π/2, and hours advance clockwise (negative).
    private func drawAngle(hour: Int) -> CGFloat {
        .pi / 2 - CGFloat(hour) / 24 * (.pi * 2)
    }

    private func drawSpoke(_ ctx: CGContext, from: CGPoint, to: CGPoint, color: NSColor, width: CGFloat) {
        ctx.setLineCap(.round)
        ctx.setLineWidth(width)
        ctx.setStrokeColor(color.cgColor)
        ctx.move(to: from)
        ctx.addLine(to: to)
        ctx.strokePath()
    }

    private func drawCenter(center: CGPoint, radius: CGFloat) {
        guard let peak = ListeningHour.peak(of: buckets) else { return }
        let caption = line(String(localized: "PEAK"), .systemFont(ofSize: 11, weight: .semibold), MacColors.secondaryLabel, within: radius * 1.5)
        let value = line(ListeningHour.label(peak), .systemFont(ofSize: 20, weight: .bold), MacColors.primaryLabel, within: radius * 1.8)
        let bottom = center.y - (caption.size().height + value.size().height) / 2
        value.draw(at: CGPoint(x: center.x - value.size().width / 2, y: bottom))
        caption.draw(at: CGPoint(x: center.x - caption.size().width / 2, y: bottom + value.size().height))
    }

    /// A line of text in the middle of the clock, in smaller letters where it would reach the hours around it.
    private func line(_ text: String, _ font: NSFont, _ color: NSColor, within room: CGFloat) -> NSAttributedString {
        let width = (text as NSString).size(withAttributes: [.font: font]).width
        let fitting = font.withSize(font.pointSize * min(1, room / max(width, 1)))
        return NSAttributedString(string: text, attributes: [.font: fitting, .foregroundColor: color])
    }

    private func rebuildTooltips() {
        removeAllToolTips()
        tooltipOwners = []
        guard bounds.width > 0 else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let outer = min(bounds.width, bounds.height) / 2 - 6
        let inner = outer * 0.42
        for hour in 0..<24 {
            let angle = drawAngle(hour: hour)
            let mid = (inner + outer) / 2
            let point = CGPoint(x: center.x + cos(angle) * mid, y: center.y + sin(angle) * mid)
            let rect = NSRect(x: point.x - 9, y: point.y - 9, width: 18, height: 18)
            let plays = buckets[hour]
            let owner = String(localized: "\(ListeningHour.label(hour)) — \(plays) plays") as NSString
            tooltipOwners.append(owner)
            addToolTip(rect, owner: owner, userData: nil)
        }
    }
}

/// The streak calendar of the listening history: the year that ends today, or as much of a longer history as fits the page, with the
/// months named along the top and a tooltip on every day.
final class MacHeatmapView: NSView {

    private static let days: ClosedRange<Double> = 5.5...14
    private static let monthsHeight: CGFloat = 16
    private static let outsidePeriodAlpha: CGFloat = 0.35

    private var counts: [Date: Int] = [:]
    private var tint: NSColor = .systemGreen
    private var dimBefore: Date?
    private var room: CGFloat = 0
    private var grid: StreakCalendar?
    private var tooltipOwners: [NSString] = []
    private lazy var height = heightAnchor.constraint(equalToConstant: Self.monthsHeight)

    override var isFlipped: Bool { true }

    /// `dimBefore` marks where the selected period begins: days earlier than
    /// it still show their intensity but at a fraction of the strength, so a
    /// short period reads as a window onto a longer calendar.
    func configure(counts: [Date: Int], tint: NSColor, dimBefore: Date? = nil) {
        self.counts = counts
        self.tint = tint
        self.dimBefore = dimBefore.map { Calendar.current.startOfDay(for: $0) }
        arrange()
        let active = counts.values.filter { $0 > 0 }.count
        setAccessibilityRole(.image)
        setAccessibilityLabel(String(localized: "Listening heatmap, \(active) active days"))
    }

    /// Gives the calendar a row `width` points wide. It is as high as its days are large there.
    func fit(in width: CGFloat) {
        guard width != room else { return }
        room = width
        arrange()
    }

    private func arrange() {
        grid = StreakCalendar(
            width: room, cells: Self.days, earliest: counts.keys.min(), leastWeeks: LastFMStatsService.calendarHeatmapWeeks,
            now: Date(), calendar: .current
        )
        height.constant = Self.monthsHeight + (grid?.height ?? 0)
        height.isActive = true
        needsDisplay = true
        rebuildTooltips()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let grid else { return }
        drawMonths(of: grid)
        let highest = max(counts.values.max() ?? 0, 1)
        forEachDay(of: grid) { day, square in
            color(for: day, highest: highest).setFill()
            NSBezierPath(roundedRect: square, xRadius: grid.cell * 0.28, yRadius: grid.cell * 0.28).fill()
        }
    }

    private func drawMonths(of grid: StreakCalendar) {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMM")
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9, weight: .semibold), .foregroundColor: MacColors.secondaryLabel,
        ]
        let name = { (day: Date) in formatter.string(from: day) as NSString }
        for month in grid.months(measure: { name($0).size(withAttributes: attributes).width }) {
            name(month.day).draw(at: NSPoint(x: month.x, y: 0), withAttributes: attributes)
        }
    }

    private func forEachDay(of grid: StreakCalendar, _ body: (Date, NSRect) -> Void) {
        for week in 0..<grid.weeks {
            for weekday in 0..<StreakCalendar.daysInWeek {
                guard let day = grid.day(week: week, weekday: weekday) else { continue }
                let origin = NSPoint(x: CGFloat(week) * grid.weekStep, y: Self.monthsHeight + CGFloat(weekday) * grid.dayStep)
                body(day, NSRect(origin: origin, size: NSSize(width: grid.cell, height: grid.cell)))
            }
        }
    }

    private func rebuildTooltips() {
        removeAllToolTips()
        tooltipOwners = []
        guard let grid else { return }
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMdyyyy")
        forEachDay(of: grid) { day, square in
            let count = counts[day] ?? 0
            let owner = String(localized: "\(formatter.string(from: day)) — \(count) plays") as NSString
            tooltipOwners.append(owner)
            addToolTip(square, owner: owner, userData: nil)
        }
    }

    private func color(for day: Date, highest: Int) -> NSColor {
        guard let count = counts[day], count > 0 else { return MacColors.fill(0.06) }
        let strength = 0.25 + 0.65 * min(1, CGFloat(count) / CGFloat(highest))
        let isOutside = dimBefore.map { day < $0 } ?? false
        return tint.withAlphaComponent(isOutside ? strength * Self.outsidePeriodAlpha : strength)
    }
}
