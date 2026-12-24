import FlaccyCore
import UIKit

/// The frame every behind-the-song card shares: a quiet glass-like panel with a small capitalised heading, its own
/// content, and an optional action at its foot. Cheap to draw (no blur), so it scrolls over the moving backdrop at
/// full rate.
class BehindTheSongCardView: UIView {

    let card: BehindTheSongCard
    let content = UIStackView()
    private let heading = UILabel()
    private let glyph = UIImageView()
    private let footer = UIButton(type: .system)
    private var footerAction: (() -> Void)?
    private(set) var accent: UIColor = .white

    init(card: BehindTheSongCard) {
        self.card = card
        super.init(frame: .zero)
        backgroundColor = UIColor.white.withAlphaComponent(0.075)
        layer.cornerRadius = 24
        layer.cornerCurve = .continuous
        layer.borderWidth = 1 / UIScreen.main.scale
        layer.borderColor = UIColor.white.withAlphaComponent(0.12).cgColor
        accessibilityIdentifier = "behindTheSong.\(card.rawValue)"

        glyph.image = UIImage(systemName: BehindTheSongCopy.symbol(card))
        glyph.keepSymbolInStep(.caption1, size: 12, weight: .bold, maxSize: 30)
        glyph.tintColor = UIColor.white.withAlphaComponent(0.6)
        glyph.keepOwnWidth()
        heading.text = BehindTheSongCopy.title(card).localizedUppercase
        heading.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: .bold))
        heading.adjustsFontForContentSizeCategory = true
        heading.setLines()
        heading.textColor = UIColor.white.withAlphaComponent(0.6)
        heading.accessibilityTraits = .header
        let headingRow = UIStackView(arrangedSubviews: [glyph, heading])
        headingRow.spacing = 6
        headingRow.alignment = .center

        content.axis = .vertical
        content.spacing = 10
        content.alignment = .fill

        footer.titleLabel?.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold))
        footer.titleLabel?.adjustsFontForContentSizeCategory = true
        footer.contentHorizontalAlignment = .leading
        footer.tintColor = .white
        footer.isHidden = true
        footer.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.footerAction?()
        }, for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [headingRow, content, footer])
        stack.axis = .vertical
        stack.spacing = 14
        stack.setCustomSpacing(16, after: content)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The card's way onward, such as Open Artist; tapping it plays the light haptic every control here plays.
    func setFooter(_ title: String?, symbol: String = "chevron.forward", action: (() -> Void)?) {
        footerAction = action
        footer.isHidden = title == nil || action == nil
        guard let title else { return }
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        configuration.imagePlacement = .trailing
        configuration.imagePadding = 4
        configuration.sitFlush()
        configuration.baseForegroundColor = .white
        footer.configuration = configuration
        footer.accessibilityLabel = title
    }

    func setAccent(_ color: UIColor) {
        accent = color
        accentDidChange()
    }

    func accentDidChange() {}

    static func label(size: CGFloat, weight: UIFont.Weight, alpha: CGFloat = 1, style: UIFont.TextStyle = .body, lines: Int = 0) -> UILabel {
        let label = WholeWordLabel()
        label.font = UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: size, weight: weight))
        label.adjustsFontForContentSizeCategory = true
        label.textColor = UIColor.white.withAlphaComponent(alpha)
        label.numberOfLines = lines
        return label
    }
}

/// A few lines of the lyrics around the one being sung, moving on with the song; a tap opens the full lyrics.
final class BehindTheSongLyricsCard: BehindTheSongCardView {

    private var lines: [UILabel] = []
    private var lyrics: Lyrics?
    private var shownIndex: Int?
    var onOpen: (() -> Void)?

    init() {
        super.init(card: .lyrics)
        content.spacing = 6
        for _ in 0..<4 {
            let line = Self.label(size: 22, weight: .bold, style: .title2)
            line.setLines(2, large: 0)
            lines.append(line)
            content.addArrangedSubview(line)
        }
        setFooter(BehindTheSongCopy.openLyrics) { [weak self] in self?.onOpen?() }
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func accentDidChange() {
        backgroundColor = accent.withAlphaComponent(0.42)
    }

    func show(_ lyrics: Lyrics?) {
        self.lyrics = lyrics
        shownIndex = nil
        update(time: AudioPlayer.shared.currentTime, animated: false)
    }

    /// Moves the window of lines to the one sung at `time`: the line before it, the line itself in full white, and
    /// the two after it, so the card reads like the lyrics panel seen through a slot.
    func update(time: TimeInterval, animated: Bool) {
        guard let lyrics else { return }
        let window = BehindTheSong.lyricsWindow(lyrics.document, at: lyrics.songTime(at: time))
        guard window.position != shownIndex else { return }
        shownIndex = window.position
        let apply = {
            for (index, label) in self.lines.enumerated() {
                label.text = index < window.lines.count ? window.lines[index] : nil
                label.isHidden = index >= window.lines.count
                label.textColor = UIColor.white.withAlphaComponent(window.isLit(index) ? 1 : 0.45)
            }
            self.accessibilityLabel = BehindTheSongCopy.title(.lyrics) + ", " + window.lines.joined(separator: " ")
        }
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            apply()
            return
        }
        UIView.transition(with: content, duration: 0.35, options: [.transitionCrossDissolve, .allowUserInteraction], animations: apply)
    }

    override func accessibilityActivate() -> Bool {
        onOpen?()
        return true
    }
}

/// The person's own history with the song: where it stands among everything they play, how often and how long, a
/// bar for each year, and when they first and last heard it.
final class BehindTheSongYouCard: BehindTheSongCardView {

    private let headline = BehindTheSongCardView.label(size: 26, weight: .heavy, style: .title1)
    private let tally = BehindTheSongCardView.label(size: 16, weight: .semibold, alpha: 0.85, style: .callout)
    private let chart = BehindTheSongYearBars()
    private let dates = BehindTheSongCardView.label(size: 14, weight: .medium, alpha: 0.6, style: .footnote)

    init() {
        super.init(card: .you)
        content.addArrangedSubview(headline)
        content.addArrangedSubview(tally)
        content.addArrangedSubview(chart)
        content.addArrangedSubview(dates)
        content.setCustomSpacing(4, after: headline)
        content.setCustomSpacing(16, after: tally)
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func accentDidChange() {
        chart.accent = accent
    }

    func show(_ listening: SongListening, seconds: Int64, artist: String) {
        headline.text = BehindTheSongCopy.headline(listening.standing, artist: artist)
        let line = BehindTheSongCopy.tally(listening.standing, plays: listening.plays, seconds: seconds)
        tally.text = line
        tally.isHidden = line == nil
        let years = listening.timeline(limit: 12)
        chart.years = years
        chart.isHidden = years.count < 2
        var parts: [String] = []
        if let first = listening.firstTimestamp { parts.append(BehindTheSongCopy.firstPlayed(first)) }
        if let last = listening.lastTimestamp, listening.plays > 1 { parts.append(BehindTheSongCopy.lastPlayed(last)) }
        if let peak = listening.peakYear, years.count >= 2 { parts.append(BehindTheSongCopy.peakYear(peak)) }
        dates.text = parts.joined(separator: "\n")
        dates.isHidden = parts.isEmpty
        accessibilityLabel = [headline.text, tally.text, chart.isHidden ? nil : BehindTheSongCopy.timelineLabel(years), dates.text]
            .compactMap { $0 }.joined(separator: ". ")
    }
}

/// One bar per year of plays, the tallest the peak, with the first and last year under the ends.
final class BehindTheSongYearBars: UIView {

    var accent: UIColor = .white { didSet { setNeedsLayout() } }
    var years: [ArtistYearPlays] = [] { didSet { rebuild() } }

    private var bars: [CALayer] = []
    private var ticks: [CALayer] = []
    private var firstLabelLeading: NSLayoutConstraint?
    private let firstLabel = BehindTheSongCardView.label(size: 11, weight: .semibold, alpha: 0.5, style: .caption2)
    private let lastLabel = BehindTheSongCardView.label(size: 11, weight: .semibold, alpha: 0.5, style: .caption2)
    private static let barArea: CGFloat = 56

    override init(frame: CGRect) {
        super.init(frame: frame)
        for label in [firstLabel, lastLabel] {
            label.font = .scaled(.caption2, size: 11, weight: .semibold, maxSize: 16)
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
        }
        let firstLabelLeading = firstLabel.leadingAnchor.constraint(equalTo: leadingAnchor)
        self.firstLabelLeading = firstLabelLeading
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.barArea + 20),
            firstLabelLeading,
            firstLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
            lastLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            lastLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func rebuild() {
        (bars + ticks).forEach { $0.removeFromSuperlayer() }
        let slots = BehindTheSong.yearChartSlots(forYears: years.count)
        ticks = (0..<(slots - years.count)).map { _ in makeBar() }
        bars = years.map { _ in makeBar() }
        firstLabel.text = years.first.map { String($0.year) }
        lastLabel.text = years.count > 1 ? years.last.map { String($0.year) } : nil
        setNeedsLayout()
    }

    private func makeBar() -> CALayer {
        let bar = CALayer()
        bar.cornerRadius = 3
        bar.cornerCurve = .continuous
        layer.addSublayer(bar)
        return bar
    }

    override func layoutSubviews() {
        placeFirstLabel()
        super.layoutSubviews()
        guard !bars.isEmpty else { return }
        let peak = CGFloat(max(years.map(\.plays).max() ?? 1, 1))
        let gap = Self.gap
        let width = slotWidth
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let originX = { (slot: Int) -> CGFloat in
            let fromLeading = CGFloat(slot) * (width + gap)
            return rtl ? self.bounds.width - fromLeading - width : fromLeading
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (slot, tick) in ticks.enumerated() {
            tick.frame = CGRect(x: originX(slot), y: Self.barArea - 2, width: width, height: 2)
            tick.backgroundColor = UIColor.white.withAlphaComponent(0.12).cgColor
        }
        for (index, bar) in bars.enumerated() {
            let plays = CGFloat(years[index].plays)
            let height = plays > 0 ? max(4, Self.barArea * plays / peak) : 2
            bar.frame = CGRect(x: originX(ticks.count + index), y: Self.barArea - height, width: width, height: height)
            bar.backgroundColor = (plays == peak ? accent : UIColor.white.withAlphaComponent(plays > 0 ? 0.35 : 0.12)).cgColor
        }
        CATransaction.commit()
    }

    private static let gap: CGFloat = 4

    /// The width of one slot of the chart, a faint tick or a year's bar.
    private var slotWidth: CGFloat {
        let slots = ticks.count + bars.count
        guard slots > 0 else { return 0 }
        return (bounds.width - Self.gap * CGFloat(slots - 1)) / CGFloat(slots)
    }

    /// Moves the first year's label under the first real bar, before Auto Layout places the labels in this pass.
    private func placeFirstLabel() {
        let offset = CGFloat(ticks.count) * (slotWidth + Self.gap)
        if firstLabelLeading?.constant != offset { firstLabelLeading?.constant = offset }
    }
}
