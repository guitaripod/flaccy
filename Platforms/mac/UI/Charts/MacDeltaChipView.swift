import AppKit

/// The small pill beside a stat tile's value saying how the period compared
/// with the one just before it: an arrow and a percentage, "New", or "Even".
final class MacDeltaChipView: NSView {

    private let label = NSTextField(labelWithString: "")
    private let color: NSColor

    /// Nil for `.none`: a metric with nothing on either side has no chip.
    init?(delta: PeriodDelta, accent: NSColor) {
        guard let text = Self.text(for: delta) else { return nil }
        color = Self.color(for: delta, accent: accent)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.themedCornerRadius = 8
        layer?.cornerCurve = .continuous

        label.stringValue = text
        label.font = .monospacedDigitSystemFont(ofSize: 10, weight: .bold)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(text)
        paint()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
    }

    /// The pill is a veil of the colour and the words are the colour itself, taken towards white on a dark page and
    /// towards black on a light one.
    private func paint() {
        let isDark = effectiveAppearance.isDark
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = color.withAlphaComponent(0.22).cgColor
            label.textColor = color.blended(withFraction: isDark ? 0.55 : 0.4, of: isDark ? .white : .black) ?? color
        }
    }

    static func text(for delta: PeriodDelta) -> String? {
        switch delta {
        case .none: nil
        case .up(let percent): "\u{25B2} \(percent)%"
        case .down(let percent): "\u{25BC} \(percent)%"
        case .new: String(localized: "New")
        case .even: String(localized: "Even")
        }
    }

    private static func color(for delta: PeriodDelta, accent: NSColor) -> NSColor {
        switch delta {
        case .up, .new: accent
        case .down: NSColor(red: 0.96, green: 0.50, blue: 0.38, alpha: 1)
        case .even, .none: MacColors.secondaryLabel
        }
    }
}
