import FlaccyCore
import MidgarCore
import UIKit

/// "You & the artist": the person's own history with them, which no streaming service's artist page can show from a
/// local library: how often, for how long, where they rank, how much of the catalogue has been heard, and a bar per
/// year from the first play to now, quiet years and all.
final class ArtistListeningCell: UICollectionViewCell {

    var onPlayUnheard: (() -> Void)?

    private let card = UIView()
    private let titleLabel = UILabel()
    private let statsGrid = UIStackView()
    private let chart = ArtistYearChartView()
    private let storyLabel = UILabel()
    private let unheardButton = UIButton(type: .system)
    private let body = UIStackView()
    private let column = UIStackView()
    private var chartHeight: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        card.backgroundColor = UIColor.white.withAlphaComponent(0.06)
        card.layer.cornerRadius = 20
        card.layer.cornerCurve = .continuous
        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)

        titleLabel.font = .scaled(.title3, size: 20, weight: .bold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 2
        titleLabel.accessibilityTraits = .header

        statsGrid.axis = .vertical
        statsGrid.spacing = 16

        storyLabel.font = .scaled(.footnote, size: 13, weight: .regular)
        storyLabel.adjustsFontForContentSizeCategory = true
        storyLabel.textColor = .white.withAlphaComponent(0.62)
        storyLabel.numberOfLines = 0

        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        config.baseForegroundColor = .black
        config.image = UIImage(systemName: "sparkles", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        config.imagePadding = 6
        config.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
        unheardButton.configuration = config
        unheardButton.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            self?.onPlayUnheard?()
        }, for: .touchUpInside)

        body.spacing = 24
        body.alignment = .center
        body.addArrangedSubview(statsGrid)
        body.addArrangedSubview(chart)

        column.axis = .vertical
        column.spacing = 18
        column.alignment = .fill
        for view in [titleLabel, body, storyLabel] { column.addArrangedSubview(view) }
        let buttonRow = UIStackView(arrangedSubviews: [unheardButton, UIView()])
        column.addArrangedSubview(buttonRow)
        column.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(column)

        chartHeight = chart.heightAnchor.constraint(equalToConstant: 150)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            column.topAnchor.constraint(equalTo: card.topAnchor, constant: 20),
            column.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -20),
            column.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            column.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
            chartHeight,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func preferredLayoutAttributesFitting(_ attributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        arrange(forWidth: attributes.size.width)
        return super.preferredLayoutAttributesFitting(attributes)
    }

    /// Side by side from 700 points, the stats above the timeline below that.
    private func arrange(forWidth width: CGFloat) {
        let wide = width >= 700
        body.axis = wide ? .horizontal : .vertical
        body.alignment = wide ? .center : .fill
    }

    func configure(artist: String, facts: ArtistListeningFacts, listening: ArtistListening, unheard: Int, accent: UIColor) {
        titleLabel.text = String(localized: "You & \(artist)")
        statsGrid.arrangedSubviews.forEach { $0.removeFromSuperview() }
        var tiles: [(String, String)] = [
            (facts.plays.formatted(), String(localized: "Plays")),
            (ArtistPageCopy.listened(facts.seconds), String(localized: "Listened")),
        ]
        if let rank = facts.rank { tiles.append(("#\(rank.formatted())", String(localized: "Of Your Artists"))) }
        if facts.owned > 0 { tiles.append(("\(facts.heard.formatted()) / \(facts.owned.formatted())", String(localized: "Of Their Songs Heard"))) }
        for pair in stride(from: 0, to: tiles.count, by: 2) {
            let row = UIStackView()
            row.spacing = 28
            row.distribution = .fillEqually
            for tile in tiles[pair..<min(pair + 2, tiles.count)] { row.addArrangedSubview(Self.statTile(value: tile.0, caption: tile.1)) }
            if tiles.count - pair == 1 { row.addArrangedSubview(UIView()) }
            statsGrid.addArrangedSubview(row)
        }
        chart.configure(years: listening.years, peak: listening.peakYear?.year, accent: accent)
        chart.isHidden = listening.years.count < 2
        storyLabel.text = ArtistPageCopy.story(listening)
        storyLabel.isHidden = storyLabel.text == nil
        unheardButton.configuration?.title = String(localized: "Play \(unheard) Unheard Songs")
        unheardButton.configuration?.baseBackgroundColor = accent
        unheardButton.superview?.isHidden = unheard == 0
        arrange(forWidth: bounds.width > 0 ? bounds.width : 360)
    }

    private static func statTile(value: String, caption: String) -> UIView {
        let valueLabel = UILabel()
        valueLabel.text = value
        valueLabel.font = UIFontMetrics(forTextStyle: .title1).scaledFont(for: .monospacedDigitSystemFont(ofSize: 28, weight: .bold), maximumPointSize: 40)
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.textColor = .white
        valueLabel.adjustsFontSizeToFitWidth = true
        valueLabel.minimumScaleFactor = 0.6
        let captionLabel = UILabel()
        captionLabel.attributedText = NSAttributedString(string: caption.localizedUppercase, attributes: [.kern: 0.8])
        captionLabel.font = .scaled(.caption2, size: 11, weight: .semibold, maxSize: 18)
        captionLabel.adjustsFontForContentSizeCategory = true
        captionLabel.textColor = .white.withAlphaComponent(0.5)
        captionLabel.setLines(2, large: 3)
        let stack = UIStackView(arrangedSubviews: [valueLabel, captionLabel])
        stack.axis = .vertical
        stack.spacing = 2
        stack.isAccessibilityElement = true
        stack.accessibilityLabel = "\(caption): \(value)"
        return stack
    }
}

/// One bar per year, the peak year in the accent and the rest softer. A tap or a drag names a bar's year and plays.
/// The bars rise once the first time the chart shows.
final class ArtistYearChartView: UIView {

    private static let maxBarWidth: CGFloat = 44
    private static let gap: CGFloat = 5
    private static let labelBand: CGFloat = 18

    private var years: [ArtistYearPlays] = []
    private var peak: Int?
    private var accent: UIColor = .white
    private var selected: Int?
    private var rise: CGFloat = 1
    private var hasRisen = false
    private var displayLink: CADisplayLink?
    private var riseStart: CFTimeInterval = 0
    private let callout = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        callout.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        callout.textColor = .white
        callout.textAlignment = .center
        callout.isHidden = true
        addSubview(callout)
        addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(scrub(_:))))
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        addGestureRecognizer(tap)
        isAccessibilityElement = true
        accessibilityTraits = .image
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(years: [ArtistYearPlays], peak: Int?, accent: UIColor) {
        let changed = years != self.years
        self.years = years
        self.peak = peak
        self.accent = accent
        if changed { selected = nil; callout.isHidden = true }
        accessibilityLabel = String(localized: "Plays by year")
        accessibilityValue = years.filter { $0.plays > 0 }.map { "\(String($0.year)): \(ArtistPageCopy.plays($0.plays))" }.joined(separator: ", ")
        setNeedsDisplay()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, !hasRisen, !years.isEmpty else { return }
        hasRisen = true
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        rise = 0
        riseStart = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.preferredFrameRateRange = MidgarFrameRate.motion.range(on: self)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    override func removeFromSuperview() {
        displayLink?.invalidate()
        displayLink = nil
        super.removeFromSuperview()
    }

    @objc private func step() {
        let progress = min(1, (CACurrentMediaTime() - riseStart) / 0.7)
        rise = CGFloat(1 - pow(1 - progress, 3))
        setNeedsDisplay()
        if progress >= 1 {
            displayLink?.invalidate()
            displayLink = nil
        }
    }

    private var barArea: CGRect {
        CGRect(x: 0, y: 22, width: bounds.width, height: max(0, bounds.height - 22 - Self.labelBand))
    }

    private func barLayout() -> (width: CGFloat, start: CGFloat) {
        let count = CGFloat(max(1, years.count))
        let width = min(Self.maxBarWidth, max(2, (bounds.width - Self.gap * (count - 1)) / count))
        let total = width * count + Self.gap * (count - 1)
        return (width, max(0, (bounds.width - total) / 2))
    }

    private func bar(at x: CGFloat) -> Int? {
        let layout = barLayout()
        let place = Int((x - layout.start) / (layout.width + Self.gap))
        return years.indices.contains(place) ? inReadingOrder(place) : nil
    }

    /// The left edge of a year's bar.
    private func edge(of index: Int, in layout: (width: CGFloat, start: CGFloat)) -> CGFloat {
        layout.start + CGFloat(inReadingOrder(index)) * (layout.width + Self.gap)
    }

    /// Turns a year into its place counted from the left and back: the same number, or counted from the other end where
    /// reading starts at the right.
    private func inReadingOrder(_ index: Int) -> Int {
        effectiveUserInterfaceLayoutDirection == .rightToLeft ? years.count - 1 - index : index
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), !years.isEmpty else { return }
        let area = barArea
        let top = CGFloat(max(1, years.map(\.plays).max() ?? 1))
        let layout = barLayout()
        let labelEvery = max(1, Int(ceil(CGFloat(years.count) * 34 / max(1, bounds.width))))
        let labelAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
            .foregroundColor: UIColor.white.withAlphaComponent(0.45),
        ]
        for (index, year) in years.enumerated() {
            let x = edge(of: index, in: layout)
            let height = year.plays > 0 ? max(3, area.height * CGFloat(year.plays) / top * rise) : 2
            let barRect = CGRect(x: x, y: area.maxY - height, width: layout.width, height: height)
            let isPeak = year.year == peak
            let isSelected = index == selected
            let color = isPeak || isSelected ? accent : UIColor.white.withAlphaComponent(year.plays > 0 ? 0.32 : 0.12)
            context.setFillColor(color.cgColor)
            let radius = min(5, layout.width / 2)
            let path = UIBezierPath(roundedRect: barRect, byRoundingCorners: [.topLeft, .topRight], cornerRadii: CGSize(width: radius, height: radius))
            path.fill()
            let isEdge = index == 0 || index == years.count - 1
            if isEdge || index % labelEvery == 0 || isPeak {
                let text = NSAttributedString(string: "'" + String(year.year.asYear().suffix(2)), attributes: labelAttributes)
                let size = text.size()
                text.draw(at: CGPoint(x: x + (layout.width - size.width) / 2, y: area.maxY + 4))
            }
        }
    }

    @objc private func scrub(_ gesture: UILongPressGestureRecognizer) {
        select(bar(at: gesture.location(in: self).x))
        if gesture.state == .ended || gesture.state == .cancelled {
            UIView.animate(withDuration: 0.25, delay: 1.2) { self.callout.alpha = 0 }
        }
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        select(bar(at: gesture.location(in: self).x))
    }

    private func select(_ index: Int?) {
        guard let index, index != selected else { return }
        selected = index
        UISelectionFeedbackGenerator().selectionChanged()
        let year = years[index]
        callout.text = [year.year.asYear(), ArtistPageCopy.plays(year.plays)].joinedByDots()
        callout.sizeToFit()
        let layout = barLayout()
        let center = edge(of: index, in: layout) + layout.width / 2
        callout.frame.size.width += 8
        callout.center = CGPoint(x: min(max(callout.bounds.width / 2, center), bounds.width - callout.bounds.width / 2), y: 9)
        callout.alpha = 1
        callout.isHidden = false
        setNeedsDisplay()
    }
}
