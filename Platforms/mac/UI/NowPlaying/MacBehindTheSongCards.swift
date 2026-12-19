import AppKit
import FlaccyCore

/// The frame every Mac behind-the-song card shares: a quiet panel in the window's appearance with a small capitalised
/// heading, its own content, and an optional link at its foot.
class MacBehindTheSongCardView: NSView {

    let content = NSStackView()
    private let footer = MacBehindTheSongLink()
    private(set) var accent: NSColor = .controlAccentColor

    init(card: BehindTheSongCard) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityIdentifier("behindTheSong.\(card.rawValue)")

        let glyph = NSImageView(image: NSImage(systemSymbolName: BehindTheSongCopy.symbol(card), accessibilityDescription: nil) ?? NSImage())
        glyph.symbolConfiguration = .init(pointSize: 10, weight: .bold)
        glyph.contentTintColor = .secondaryLabelColor
        let heading = NSTextField(labelWithString: BehindTheSongCopy.title(card).localizedUppercase)
        heading.font = .systemFont(ofSize: 10, weight: .bold)
        heading.textColor = .secondaryLabelColor
        heading.setAccessibilityRole(.staticText)
        let headingRow = NSStackView(views: [glyph, heading])
        headingRow.spacing = 5

        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 6

        footer.isHidden = true
        let stack = NSStackView(views: [headingRow, content, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            content.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError()
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = MacColors.fill(0.07, light: 0.045).cgColor(for: effectiveAppearance)
    }

    func setFooter(_ title: String, action: @escaping () -> Void) {
        footer.configure(title: title, action: action)
        footer.isHidden = false
    }

    func setAccent(_ color: NSColor) {
        accent = color
        accentDidChange()
    }

    func accentDidChange() {}

    /// Adds a label that wraps to the card's width.
    func addLabel(_ label: NSTextField) {
        content.addArrangedSubview(label)
        label.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
    }

    static func label(size: CGFloat, weight: NSFont.Weight, color: NSColor = .labelColor, lines: Int = 0) -> MacBehindTheSongLabel {
        let label = MacBehindTheSongLabel(wrappingLabelWithString: "")
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        label.maximumNumberOfLines = lines
        label.isSelectable = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }
}

/// A wrapping label that learns its width from the layout, so it wraps at whatever width the column is dragged to.
final class MacBehindTheSongLabel: NSTextField {
    override func layout() {
        super.layout()
        guard abs(preferredMaxLayoutWidth - bounds.width) > 0.5 else { return }
        preferredMaxLayoutWidth = bounds.width
        invalidateIntrinsicContentSize()
    }
}

/// The link at the foot of a card: a word and a chevron in the accent, with the pointing hand over it.
final class MacBehindTheSongLink: NSButton {
    private var handler: (() -> Void)?

    func configure(title: String, action: @escaping () -> Void) {
        handler = action
        isBordered = false
        bezelStyle = .inline
        target = self
        self.action = #selector(run)
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
        ])
        image = NSImage(systemSymbolName: "chevron.forward", accessibilityDescription: nil)
        symbolConfiguration = .init(pointSize: 9, weight: .bold)
        imagePosition = .imageTrailing
        contentTintColor = .labelColor
        setAccessibilityLabel(title)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    @objc private func run() {
        handler?()
    }
}

/// A few lines of the lyrics around the one being sung, moving on with the song; the link opens the full lyrics.
final class MacBehindTheSongLyricsCard: MacBehindTheSongCardView {

    private var lines: [MacBehindTheSongLabel] = []
    private var lyrics: Lyrics?
    private var shownIndex: Int?
    var onOpen: (() -> Void)?

    init() {
        super.init(card: .lyrics)
        content.spacing = 4
        for _ in 0..<4 {
            let line = Self.label(size: 17, weight: .bold, lines: 2)
            lines.append(line)
            addLabel(line)
        }
        setFooter(BehindTheSongCopy.openLyrics) { [weak self] in self?.onOpen?() }
    }

    func show(_ lyrics: Lyrics?) {
        self.lyrics = lyrics
        shownIndex = nil
        update(time: AudioPlayer.shared.currentTime, animated: false)
    }

    func update(time: TimeInterval, animated: Bool) {
        guard let lyrics else { return }
        let window = BehindTheSong.lyricsWindow(lyrics.document, at: lyrics.songTime(at: time))
        guard window.position != shownIndex else { return }
        shownIndex = window.position
        for (index, label) in lines.enumerated() {
            label.stringValue = index < window.lines.count ? window.lines[index] : ""
            label.isHidden = index >= window.lines.count
            label.textColor = window.isLit(index) ? .labelColor : .tertiaryLabelColor
        }
        setAccessibilityLabel(BehindTheSongCopy.title(.lyrics) + ", " + window.lines.joined(separator: " "))
    }

    override func accentDidChange() {
        needsDisplay = true
    }
}

/// The person's own history with the song: where it stands, how often and how long, a bar per year, and when.
final class MacBehindTheSongYouCard: MacBehindTheSongCardView {

    private let headline = MacBehindTheSongCardView.label(size: 20, weight: .heavy)
    private let tally = MacBehindTheSongCardView.label(size: 13, weight: .semibold, color: .secondaryLabelColor)
    private let chart = MacBehindTheSongYearBars()
    private let dates = MacBehindTheSongCardView.label(size: 11, weight: .medium, color: .tertiaryLabelColor)

    init() {
        super.init(card: .you)
        addLabel(headline)
        addLabel(tally)
        content.addArrangedSubview(chart)
        chart.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        addLabel(dates)
        content.setCustomSpacing(2, after: headline)
        content.setCustomSpacing(12, after: tally)
    }

    override func accentDidChange() {
        chart.accent = accent
    }

    func show(_ listening: SongListening, seconds: Int64, artist: String) {
        headline.stringValue = BehindTheSongCopy.headline(listening.standing, artist: artist)
        let line = BehindTheSongCopy.tally(listening.standing, plays: listening.plays, seconds: seconds)
        tally.stringValue = line ?? ""
        tally.isHidden = line == nil
        let years = listening.timeline(limit: 10)
        chart.years = years
        chart.isHidden = years.count < 2
        var parts: [String] = []
        if let first = listening.firstTimestamp { parts.append(BehindTheSongCopy.firstPlayed(first)) }
        if let last = listening.lastTimestamp, listening.plays > 1 { parts.append(BehindTheSongCopy.lastPlayed(last)) }
        if let peak = listening.peakYear, years.count >= 2 { parts.append(BehindTheSongCopy.peakYear(peak)) }
        dates.stringValue = parts.joined(separator: "\n")
        dates.isHidden = parts.isEmpty
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel([headline.stringValue, tally.stringValue, chart.isHidden ? nil : BehindTheSongCopy.timelineLabel(years), dates.stringValue]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". "))
    }
}

/// One bar per year of plays, the tallest in the accent, the first and last year under the ends.
final class MacBehindTheSongYearBars: NSView {

    var accent: NSColor = .controlAccentColor { didSet { needsLayout = true } }
    var years: [ArtistYearPlays] = [] { didSet { rebuild() } }

    private var bars: [CALayer] = []
    private var ticks: [CALayer] = []
    private var firstLabelLeading: NSLayoutConstraint?
    private let firstLabel = NSTextField(labelWithString: "")
    private let lastLabel = NSTextField(labelWithString: "")
    private static let barArea: CGFloat = 44

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        for label in [firstLabel, lastLabel] {
            label.font = .systemFont(ofSize: 10, weight: .semibold)
            label.textColor = .tertiaryLabelColor
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
        }
        let firstLabelLeading = firstLabel.leadingAnchor.constraint(equalTo: leadingAnchor)
        self.firstLabelLeading = firstLabelLeading
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.barArea + 16),
            firstLabelLeading,
            firstLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
            lastLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            lastLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError()
    }

    override var isFlipped: Bool { true }

    private func rebuild() {
        (bars + ticks).forEach { $0.removeFromSuperlayer() }
        let slots = BehindTheSong.yearChartSlots(forYears: years.count)
        ticks = (0..<(slots - years.count)).map { _ in makeBar() }
        bars = years.map { _ in makeBar() }
        firstLabel.stringValue = years.first.map { String($0.year) } ?? ""
        lastLabel.stringValue = years.count > 1 ? years.last.map { String($0.year) } ?? "" : ""
        needsLayout = true
    }

    override func layout() {
        placeFirstLabel()
        super.layout()
        guard !bars.isEmpty else { return }
        let peak = CGFloat(max(years.map(\.plays).max() ?? 1, 1))
        let gap = Self.gap
        let width = slotWidth
        let rtl = userInterfaceLayoutDirection == .rightToLeft
        let originX = { (slot: Int) -> CGFloat in
            let fromLeading = CGFloat(slot) * (width + gap)
            return rtl ? self.bounds.width - fromLeading - width : fromLeading
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for (slot, tick) in ticks.enumerated() {
                tick.frame = CGRect(x: originX(slot), y: Self.barArea - 2, width: width, height: 2)
                tick.backgroundColor = NSColor.labelColor.withAlphaComponent(0.1).cgColor
            }
            for (index, bar) in bars.enumerated() {
                let plays = CGFloat(years[index].plays)
                let height = plays > 0 ? max(3, Self.barArea * plays / peak) : 2
                bar.frame = CGRect(x: originX(ticks.count + index), y: Self.barArea - height, width: width, height: height)
                let rest = NSColor.labelColor.withAlphaComponent(plays > 0 ? 0.3 : 0.1)
                bar.backgroundColor = (plays == peak ? accent : rest).cgColor
            }
        }
        CATransaction.commit()
    }

    private static let gap: CGFloat = 3

    /// The width of one slot of the chart, a faint tick or a year's bar.
    private var slotWidth: CGFloat {
        let slots = ticks.count + bars.count
        guard slots > 0 else { return 0 }
        return (bounds.width - Self.gap * CGFloat(slots - 1)) / CGFloat(slots)
    }

    /// Moves the first year's label under the first real bar; AppKit only honours a constraint changed before `super.layout()`.
    private func placeFirstLabel() {
        let offset = CGFloat(ticks.count) * (slotWidth + Self.gap)
        if firstLabelLeading?.constant != offset { firstLabelLeading?.constant = offset }
    }

    private func makeBar() -> CALayer {
        let bar = CALayer()
        bar.cornerRadius = 2.5
        bar.cornerCurve = .continuous
        layer?.addSublayer(bar)
        return bar
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }
}

extension NSColor {
    /// The colour as Core Animation needs it, resolved for the given appearance.
    func cgColor(for appearance: NSAppearance) -> CGColor {
        var resolved = cgColor
        appearance.performAsCurrentDrawingAppearance { resolved = self.cgColor }
        return resolved
    }
}
