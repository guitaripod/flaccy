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

/// GitHub-style contribution heatmap: full-width on desktop, with month labels
/// along the top edge and hover tooltips carrying per-day play counts.
final class MacHeatmapView: NSView {

    private var counts: [Date: Int] = [:]
    private var tint: NSColor = .systemGreen
    private var dimBefore: Date?
    private var tooltipOwners: [NSString] = []
    private let calendar = Calendar.current
    private let cellSpacing: CGFloat = 3
    private let labelHeight: CGFloat = 16

    static let minimumWeeks = LastFMStatsService.calendarHeatmapWeeks
    private static let outsidePeriodAlpha: CGFloat = 0.35

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 7 * 15 + 6 * cellSpacing + labelHeight)
    }

    /// `dimBefore` marks where the selected period begins: days earlier than
    /// it still show their intensity but at a fraction of the strength, so a
    /// short period reads as a window onto a longer calendar.
    func configure(counts: [Date: Int], tint: NSColor, dimBefore: Date? = nil) {
        self.counts = counts
        self.tint = tint
        self.dimBefore = dimBefore.map { calendar.startOfDay(for: $0) }
        needsDisplay = true
        rebuildTooltips()
        let active = counts.values.filter { $0 > 0 }.count
        setAccessibilityRole(.image)
        setAccessibilityLabel(String(localized: "Listening heatmap, \(active) active days"))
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
        guard let grid = gridMetrics() else { return }
        let monthFormatter = DateFormatter()
        monthFormatter.setLocalizedDateFormatFromTemplate("MMM")
        var lastLabeledMonth = -1

        for column in 0..<grid.columns {
            guard let columnStart = calendar.date(byAdding: .day, value: 7 * column, to: grid.firstColumnStart) else { continue }
            let month = calendar.component(.month, from: columnStart)
            let x = CGFloat(column) * (grid.cell + cellSpacing)
            if month != lastLabeledMonth, calendar.component(.day, from: columnStart) <= 7 || column == 0 {
                lastLabeledMonth = month
                (monthFormatter.string(from: columnStart) as NSString).draw(
                    at: CGPoint(x: x, y: 0),
                    withAttributes: [
                        .font: NSFont.systemFont(ofSize: 9, weight: .semibold),
                        .foregroundColor: MacColors.tertiaryLabel,
                    ]
                )
            }
            for row in 0..<7 {
                guard let day = calendar.date(byAdding: .day, value: row, to: columnStart) else { continue }
                if day > grid.today { continue }
                let count = counts[day] ?? 0
                let y = labelHeight + CGFloat(row) * (grid.cell + cellSpacing)
                let cellRect = CGRect(x: x, y: y, width: grid.cell, height: grid.cell)
                let path = NSBezierPath(roundedRect: cellRect, xRadius: grid.cell * 0.28, yRadius: grid.cell * 0.28)
                cellColor(for: day, count: count, max: grid.maxCount).setFill()
                path.fill()
            }
        }
    }

    private struct GridMetrics {
        let columns: Int
        let cell: CGFloat
        let firstColumnStart: Date
        let today: Date
        let maxCount: Int
    }

    private func gridMetrics() -> GridMetrics? {
        let gridHeight = bounds.height - labelHeight
        let heightCell = (gridHeight - 6 * cellSpacing) / 7
        guard heightCell > 0, bounds.width > 0 else { return nil }

        let today = calendar.startOfDay(for: Date())
        let weekday = calendar.component(.weekday, from: today) - 1
        guard let lastColumnStart = calendar.date(byAdding: .day, value: -weekday, to: today) else { return nil }

        let earliest = counts.keys.min().map { calendar.startOfDay(for: $0) } ?? today
        let earliestWeekday = calendar.component(.weekday, from: earliest) - 1
        let dataStart = calendar.date(byAdding: .day, value: -earliestWeekday, to: earliest) ?? lastColumnStart
        let trailingStart = calendar.date(byAdding: .day, value: -7 * (Self.minimumWeeks - 1), to: lastColumnStart) ?? dataStart
        let firstColumnStart = min(dataStart, trailingStart)
        let spanDays = calendar.dateComponents([.day], from: firstColumnStart, to: lastColumnStart).day ?? 0
        let columns = max(1, spanDays / 7 + 1)

        let widthCell = (bounds.width - CGFloat(columns - 1) * cellSpacing) / CGFloat(columns)
        let cell = max(1, min(heightCell, widthCell))
        return GridMetrics(
            columns: columns, cell: cell, firstColumnStart: firstColumnStart,
            today: today, maxCount: max(counts.values.max() ?? 0, 1)
        )
    }

    private func rebuildTooltips() {
        removeAllToolTips()
        tooltipOwners = []
        guard let grid = gridMetrics() else { return }
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMdyyyy")
        for column in 0..<grid.columns {
            guard let columnStart = calendar.date(byAdding: .day, value: 7 * column, to: grid.firstColumnStart) else { continue }
            for row in 0..<7 {
                guard let day = calendar.date(byAdding: .day, value: row, to: columnStart) else { continue }
                if day > grid.today { continue }
                let count = counts[day] ?? 0
                let rect = NSRect(
                    x: CGFloat(column) * (grid.cell + cellSpacing),
                    y: labelHeight + CGFloat(row) * (grid.cell + cellSpacing),
                    width: grid.cell, height: grid.cell
                )
                let owner = String(localized: "\(formatter.string(from: day)) — \(count) plays") as NSString
                tooltipOwners.append(owner)
                addToolTip(rect, owner: owner, userData: nil)
            }
        }
    }

    private func cellColor(for day: Date, count: Int, max: Int) -> NSColor {
        let base = color(for: count, max: max)
        guard let dimBefore, day < dimBefore else { return base }
        return base.withAlphaComponent(base.alphaComponent * Self.outsidePeriodAlpha)
    }

    private func color(for count: Int, max: Int) -> NSColor {
        guard count > 0 else { return MacColors.fill(0.06) }
        let fraction = min(1, CGFloat(count) / CGFloat(max))
        return tint.withAlphaComponent(0.25 + 0.65 * fraction)
    }
}
