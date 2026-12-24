import AppKit
import FlaccyCore

/// "You & the artist" on the Mac: plays, time listened, the artist's rank among the person's, how much of their
/// catalogue has been heard, a bar per year, the story line and Play Unheard, side by side when the page is wide.
final class MacArtistListeningCard: NSView {

    var onPlayUnheard: (() -> Void)?

    private let body = NSStackView()
    private let grid: NSGridView

    init(artist: String, facts: ArtistListeningFacts, listening: ArtistListening, unheard: Int, accent: NSColor) {
        var tiles: [(String, String)] = [
            (facts.plays.formatted(), String(localized: "Plays")),
            (ArtistPageCopy.listened(facts.seconds), String(localized: "Listened")),
        ]
        if let rank = facts.rank { tiles.append(("#\(rank.formatted())", String(localized: "Of Your Artists"))) }
        if facts.owned > 0 { tiles.append(("\(facts.heard.formatted()) / \(facts.owned.formatted())", String(localized: "Of Their Songs Heard"))) }
        grid = NSGridView(views: stride(from: 0, to: tiles.count, by: 2).map { start in
            tiles[start..<min(start + 2, tiles.count)].map { Self.tile(value: $0.0, caption: $0.1) } + (tiles.count - start == 1 ? [NSGridCell.emptyContentView] : [])
        })
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 20
        layer?.borderWidth = 0.5
        let title = NSTextField(wrappingLabelWithString: String(localized: "You & \(artist)"))
        title.font = .systemFont(ofSize: 20, weight: .bold)
        title.textColor = MacColors.primaryLabel

        grid.rowSpacing = 16
        grid.columnSpacing = Self.columnSpacing(wide: true)
        grid.setContentHuggingPriority(.required, for: .vertical)
        grid.setContentHuggingPriority(.required, for: .horizontal)

        let chart = MacYearChartView(years: listening.years, peak: listening.peakYear?.year, accent: accent)
        chart.translatesAutoresizingMaskIntoConstraints = false
        chart.isHidden = listening.years.isEmpty
        body.orientation = .horizontal
        body.alignment = .centerY
        body.spacing = 40
        body.addArrangedSubview(grid)
        body.addArrangedSubview(chart)

        var column: [NSView] = [title, body]
        if let story = ArtistPageCopy.story(listening) {
            let line = NSTextField(wrappingLabelWithString: story)
            line.font = .systemFont(ofSize: 12.5)
            line.textColor = MacColors.secondaryLabel
            column.append(line)
        }
        if unheard > 0 {
            let button = GlassCapsuleButton(title: String(localized: "Play \(unheard) Unheard Songs"), symbolName: "sparkles", prominent: true)
            button.onClick = { [weak self] in self?.onPlayUnheard?() }
            column.append(button)
        }
        let stack = NSStackView(views: column)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        stack.edgeInsets = NSEdgeInsets(top: 22, left: 24, bottom: 22, right: 24)
        stack.keepInsetsAcross()
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            body.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -48),
            chart.heightAnchor.constraint(equalToConstant: 150),
            chart.widthAnchor.constraint(greaterThanOrEqualToConstant: 240),
        ])
        refreshFill()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let wide = bounds.width >= 720
        let orientation: NSUserInterfaceLayoutOrientation = wide ? .horizontal : .vertical
        if body.orientation != orientation {
            body.orientation = orientation
            body.alignment = wide ? .centerY : .leading
            grid.columnSpacing = Self.columnSpacing(wide: wide)
        }
    }

    private static func columnSpacing(wide: Bool) -> CGFloat {
        wide ? 36 : 24
    }

    private func refreshFill() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = MacColors.card(0.07).cgColor
            layer?.borderColor = MacColors.cardEdge().cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshFill()
    }

    private static func tile(value: String, caption: String) -> NSView {
        let valueLabel = NSTextField(labelWithString: value)
        valueLabel.font = .monospacedDigitSystemFont(ofSize: 26, weight: .bold)
        valueLabel.textColor = MacColors.primaryLabel
        let captionLabel = NSTextField(labelWithString: "")
        captionLabel.attributedStringValue = NSAttributedString(
            string: caption.localizedUppercase,
            attributes: [.kern: 0.8, .foregroundColor: MacColors.secondaryLabel, .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold)]
        )
        captionLabel.wrap(atMost: 2)
        captionLabel.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(490), for: .horizontal)
        let stack = NSStackView(views: [valueLabel, captionLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.setAccessibilityElement(true)
        stack.setAccessibilityLabel("\(caption): \(value)")
        return stack
    }
}

/// One bar per year, the peak in the accent; hovering a bar names its year and plays.
final class MacYearChartView: NSView {

    private static let maxBarWidth: CGFloat = 40
    private static let gap: CGFloat = 5
    private static let labelBand: CGFloat = 18
    private static let calloutBand: CGFloat = 20

    private let years: [ArtistYearPlays]
    private let peak: Int?
    private let accent: NSColor
    private var hovered: Int?

    override var isFlipped: Bool { true }

    init(years: [ArtistYearPlays], peak: Int?, accent: NSColor) {
        self.years = years
        self.peak = peak
        self.accent = accent
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(String(localized: "Plays by year"))
        setAccessibilityValue(years.filter { $0.plays > 0 }.map { "\(String($0.year)): \(ArtistPageCopy.plays($0.plays))" }.joined(separator: ", "))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func layoutBars() -> (width: CGFloat, start: CGFloat) {
        let count = CGFloat(max(1, years.count))
        let width = min(Self.maxBarWidth, max(2, (bounds.width - Self.gap * (count - 1)) / count))
        let total = width * count + Self.gap * (count - 1)
        return (width, max(0, (bounds.width - total) / 2))
    }

    /// The left edge of a year's bar.
    private func edge(of index: Int, in bars: (width: CGFloat, start: CGFloat)) -> CGFloat {
        bars.start + CGFloat(inReadingOrder(index)) * (bars.width + Self.gap)
    }

    /// Turns a year into its place counted from the left and back: the same number, or counted from the other end where
    /// reading starts at the right.
    private func inReadingOrder(_ index: Int) -> Int {
        userInterfaceLayoutDirection == .rightToLeft ? years.count - 1 - index : index
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !years.isEmpty else { return }
        let area = NSRect(x: 0, y: Self.calloutBand, width: bounds.width, height: max(0, bounds.height - Self.calloutBand - Self.labelBand))
        let top = CGFloat(max(1, years.map(\.plays).max() ?? 1))
        let bars = layoutBars()
        let labelEvery = max(1, Int(ceil(CGFloat(years.count) * 34 / max(1, bounds.width))))
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
            .foregroundColor: MacColors.secondaryLabel,
        ]
        for (index, year) in years.enumerated() {
            let x = edge(of: index, in: bars)
            let height = year.plays > 0 ? max(3, area.height * CGFloat(year.plays) / top) : 2
            let rect = NSRect(x: x, y: area.maxY - height, width: bars.width, height: height)
            let lit = year.year == peak || index == hovered
            (lit ? accent : MacColors.fill(year.plays > 0 ? 0.32 : 0.12, light: year.plays > 0 ? 0.25 : 0.1)).setFill()
            NSBezierPath(roundedRect: rect, xRadius: min(4, bars.width / 2), yRadius: min(4, bars.width / 2)).fill()
            if index == 0 || index == years.count - 1 || index % labelEvery == 0 || year.year == peak {
                let text = NSAttributedString(string: "'" + String(year.year.asYear().suffix(2)), attributes: attributes)
                let size = text.size()
                text.draw(at: NSPoint(x: x + (bars.width - size.width) / 2, y: area.maxY + 4))
            }
        }
        if let hovered, years.indices.contains(hovered) {
            let year = years[hovered]
            let text = NSAttributedString(string: [year.year.asYear(), ArtistPageCopy.plays(year.plays)].joinedByDots(), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: MacColors.primaryLabel,
            ])
            let size = text.size()
            let center = edge(of: hovered, in: bars) + bars.width / 2
            text.draw(at: NSPoint(x: min(max(0, center - size.width / 2), bounds.width - size.width), y: 0))
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let x = convert(event.locationInWindow, from: nil).x
        let bars = layoutBars()
        let place = Int((x - bars.start) / (bars.width + Self.gap))
        let next = years.indices.contains(place) ? inReadingOrder(place) : nil
        guard next != hovered else { return }
        hovered = next
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = nil
        needsDisplay = true
    }
}

/// The artist's photo on its own in a sheet, scaled to fit; a click or Escape closes it.
final class MacArtistPhotoViewController: NSViewController {

    private let image: NSImage
    private let name: String

    init(image: NSImage, name: String) {
        self.image = image
        self.name = name
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let imageView = NSImageView(image: image)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.setAccessibilityLabel(String(localized: "Photo of \(name)"))
        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1200, height: 800)
        let scale = min(screen.width * 0.7 / max(1, image.size.width), screen.height * 0.75 / max(1, image.size.height), 1.5)
        imageView.frame = NSRect(x: 0, y: 0, width: image.size.width * scale, height: image.size.height * scale)
        view = imageView
    }

    override func mouseUp(with event: NSEvent) {
        dismiss(nil)
    }

    override func cancelOperation(_ sender: Any?) {
        dismiss(nil)
    }
}
