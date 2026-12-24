import AppKit

/// A Liquid Glass capsule action button with hover brightening and press
/// dimming — the desktop stand-in for the iOS haptic capsule vocabulary.
final class GlassCapsuleButton: NSControl {

    var onClick: (() -> Void)?

    /// Called when the button is shown or hidden or gets another title, for the row that shares its width out.
    var onWidthChange: (() -> Void)?

    private static let wordsInset: CGFloat = 16
    private static let symbolInset: CGFloat = 12
    private static let spacing: CGFloat = 6

    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let row = NSStackView()
    private let highlightView = NSView()
    private let hasSymbol: Bool
    private let iconOnly: Bool

    override var isEnabled: Bool {
        didSet {
            alphaValue = isEnabled ? 1 : 0.4
            setAccessibilityEnabled(isEnabled)
        }
    }

    override var isHidden: Bool {
        didSet { if isHidden != oldValue { onWidthChange?() } }
    }

    var title: String {
        get { label.stringValue }
        set {
            guard newValue != label.stringValue else { return }
            label.stringValue = newValue
            setAccessibilityLabel(newValue)
            if label.isHidden { toolTip = newValue }
            onWidthChange?()
        }
    }

    /// The symbol before the title, for a button that has one.
    var symbol: NSImage? {
        get { iconView.image }
        set {
            iconView.image = newValue
            onWidthChange?()
        }
    }

    /// Whether a row without room for the words asked for the symbol alone. The title is the tooltip then.
    var isCompact = false {
        didSet { if isCompact != oldValue { showWords() } }
    }

    /// How wide the button is with everything it has to show.
    var fullWidth: CGFloat {
        iconOnly ? symbolWidth : Self.wordsInset * 2 + label.intrinsicContentSize.width
            + (hasSymbol ? iconView.intrinsicContentSize.width + Self.spacing : 0)
    }

    /// How wide it is with its symbol alone. A button without a symbol keeps its words.
    var symbolWidth: CGFloat {
        hasSymbol ? Self.symbolInset * 2 + iconView.intrinsicContentSize.width : fullWidth
    }

    /// `iconOnly` drops the words and keeps the glyph, with the title still
    /// serving as the tooltip and the accessibility label.
    init(title: String, symbolName: String?, prominent: Bool = false, iconOnly: Bool = false) {
        hasSymbol = symbolName != nil
        self.iconOnly = iconOnly && symbolName != nil
        super.init(frame: .zero)
        wantsLayer = true

        label.stringValue = title
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .labelColor

        if let symbolName {
            iconView.image = MacSymbolImage.image(symbolName, accessibilityDescription: title)
            iconView.symbolConfiguration = .init(pointSize: 12, weight: .semibold)
            iconView.contentTintColor = .flaccyLabel
            row.addArrangedSubview(iconView)
        }
        row.addArrangedSubview(label)
        row.orientation = .horizontal
        row.spacing = Self.spacing
        showWords()

        let tint: NSColor? = prominent ? MacColors.fill(0.12) : nil
        let surface = MacLiquidGlass.surface(hosting: row, cornerRadius: 16, tint: tint)
        surface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)

        highlightView.wantsLayer = true
        highlightView.layer?.backgroundColor = MacColors.fill(0.12).cgColor
        highlightView.layer?.themedCornerRadius = 16
        highlightView.layer?.cornerCurve = .continuous
        highlightView.alphaValue = 0
        highlightView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(highlightView)

        NSLayoutConstraint.activate([
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),
            highlightView.topAnchor.constraint(equalTo: topAnchor),
            highlightView.leadingAnchor.constraint(equalTo: leadingAnchor),
            highlightView.trailingAnchor.constraint(equalTo: trailingAnchor),
            highlightView.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 32),
        ])

        speak(as: .button, title)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func showWords() {
        let symbolAlone = iconOnly || (isCompact && hasSymbol)
        let inset = symbolAlone ? Self.symbolInset : Self.wordsInset
        label.isHidden = symbolAlone
        row.edgeInsets = NSEdgeInsets(top: 8, left: inset, bottom: 8, right: inset)
        if symbolAlone {
            toolTip = title
        } else if toolTip == title {
            toolTip = nil
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow],
            owner: self,
            userInfo: nil
        ))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseEntered(with event: NSEvent) {
        animateHighlight(to: 0.6)
    }

    override func mouseExited(with event: NSEvent) {
        animateHighlight(to: 0)
    }

    override func mouseDown(with event: NSEvent) {
        animateHighlight(to: 1)
    }

    override func mouseUp(with event: NSEvent) {
        animateHighlight(to: bounds.contains(convert(event.locationInWindow, from: nil)) ? 0.6 : 0)
        if isEnabled, bounds.contains(convert(event.locationInWindow, from: nil)) {
            onClick?()
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        return press { [weak self] in self?.onClick?() }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    private func animateHighlight(to alpha: CGFloat) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            highlightView.animator().alphaValue = alpha
        }
    }
}
