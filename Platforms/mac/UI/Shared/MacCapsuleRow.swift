import AppKit

/// A row of buttons that cuts none of them. Where there is no room for every word, the glass capsules show their symbols
/// alone, the last one first, so the button a person reaches for most keeps its name the longest.
///
/// The row asks for the width all its words take and accepts less. What it asks for never depends on what it was given, so
/// a page can size itself by it.
final class MacCapsuleRow: NSView {

    private let buttons: [NSView]
    private let spacing: CGFloat

    init(_ buttons: [NSView], spacing: CGFloat) {
        self.buttons = buttons
        self.spacing = spacing
        super.init(frame: .zero)
        let stack = NSStackView(views: buttons)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = spacing
        let host = MacLiquidGlass.grouping(stack, spacing: spacing)
        host.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host)
        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: topAnchor),
            host.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setContentHuggingPriority(.defaultHigh, for: .horizontal)
        setContentCompressionResistancePriority(NSLayoutConstraint.Priority(490), for: .horizontal)
        for case let capsule as GlassCapsuleButton in buttons {
            capsule.onWidthChange = { [weak self] in self?.buttonsDidChange() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The width at which every button shows its words.
    var fullWidth: CGFloat {
        width(of: shown.map(Self.fullWidth(of:)))
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: fullWidth, height: NSView.noIntrinsicMetric)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fitWords()
    }

    override func layout() {
        super.layout()
        fitWords()
    }

    private var shown: [NSView] {
        buttons.filter { !$0.isHidden }
    }

    private func buttonsDidChange() {
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    private func fitWords() {
        guard bounds.width > 0 else { return }
        var widths = shown.map(Self.fullWidth(of:))
        for (index, button) in shown.enumerated().reversed() {
            guard let capsule = button as? GlassCapsuleButton else { continue }
            let tooWide = width(of: widths) > bounds.width + 0.5
            if tooWide { widths[index] = capsule.symbolWidth }
            capsule.isCompact = tooWide
        }
    }

    private func width(of widths: [CGFloat]) -> CGFloat {
        widths.reduce(0, +) + spacing * CGFloat(max(widths.count - 1, 0))
    }

    private static func fullWidth(of button: NSView) -> CGFloat {
        (button as? GlassCapsuleButton)?.fullWidth ?? button.fittingSize.width
    }
}
