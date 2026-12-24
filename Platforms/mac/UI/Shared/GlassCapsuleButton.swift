import AppKit

/// A Liquid Glass capsule action button with hover brightening and press
/// dimming — the desktop stand-in for the iOS haptic capsule vocabulary.
final class GlassCapsuleButton: NSControl {

    var onClick: (() -> Void)?

    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let highlightView = NSView()
    private var host: NSView?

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
        set { label.stringValue = newValue }
    }

    /// `iconOnly` drops the words and keeps the glyph, with the title still
    /// serving as the tooltip and the accessibility label.
    init(title: String, symbolName: String?, prominent: Bool = false, iconOnly: Bool = false) {
        super.init(frame: .zero)
        wantsLayer = true

        label.stringValue = title
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .labelColor

        var views: [NSView] = []
        if let symbolName {
            iconView.image = MacSymbolImage.image(symbolName, accessibilityDescription: title)
            iconView.symbolConfiguration = .init(pointSize: 12, weight: .semibold)
            iconView.contentTintColor = .flaccyLabel
            views.append(iconView)
        }
        if !(iconOnly && symbolName != nil) {
            views.append(label)
        }

        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 8, left: iconOnly ? 12 : 16, bottom: 8, right: iconOnly ? 12 : 16)

        let tint: NSColor? = prominent ? MacColors.fill(0.12) : nil
        let surface = MacLiquidGlass.surface(hosting: stack, cornerRadius: 16, tint: tint)
        surface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)
        host = surface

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
