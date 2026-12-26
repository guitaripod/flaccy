import AppKit
import MidgarCore

/// Single-line label that scrolls its overflowing text while the pointer
/// hovers it — the Music.app convention — and shows its start otherwise.
/// Scroll speed and gap match the iOS MarqueeLabel (30 pt/s, 48 pt gap).
///
/// It asks for the width of its text and gives way before anything else in
/// its row does, so a title that fits is never cut and one that does not
/// never widens the window.
final class MacMarqueeLabel: NSView {

    private let primaryLabel = NSTextField(labelWithString: "")
    private let trailingLabel = NSTextField(labelWithString: "")
    private let scrollContainer = NSView()
    private var isScrolling = false
    private var isHovered = false

    private static let gap: CGFloat = 48
    private static let pointsPerSecond: CGFloat = 30
    /// Above a stack view's wish to stay narrow, so a title that fits gets its whole width, and below everything
    /// that may resize a window.
    private static let givesWayFirst = NSLayoutConstraint.Priority(rawValue: 300)

    var text: String = "" {
        didSet {
            guard text != oldValue else { return }
            primaryLabel.stringValue = text
            trailingLabel.stringValue = text
            toolTip = text
            stopScrolling()
            invalidateIntrinsicContentSize()
            needsLayout = true
        }
    }

    var font: NSFont {
        get { primaryLabel.font ?? .systemFont(ofSize: NSFont.systemFontSize) }
        set {
            primaryLabel.font = newValue
            trailingLabel.font = newValue
            stopScrolling()
            invalidateIntrinsicContentSize()
            needsLayout = true
        }
    }

    var textColor: NSColor {
        get { primaryLabel.textColor ?? .labelColor }
        set {
            primaryLabel.textColor = newValue
            trailingLabel.textColor = newValue
        }
    }

    var alignment: NSTextAlignment = .left {
        didSet { needsLayout = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        scrollContainer.wantsLayer = true
        primaryLabel.lineBreakMode = .byClipping
        trailingLabel.lineBreakMode = .byClipping
        primaryLabel.drawsBackground = false
        trailingLabel.drawsBackground = false
        scrollContainer.addSubview(primaryLabel)
        scrollContainer.addSubview(trailingLabel)
        addSubview(scrollContainer)
        setContentCompressionResistancePriority(Self.givesWayFirst, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize { wholeTextSize }

    /// The room the text itself needs, in whole points.
    private var wholeTextSize: NSSize {
        let textSize = primaryLabel.intrinsicContentSize
        return NSSize(width: ceil(textSize.width), height: textSize.height)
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

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        evaluateScrolling()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        stopScrolling()
    }

    override func layout() {
        super.layout()
        let textSize = wholeTextSize
        let overflow = textSize.width > bounds.width + 1
        let originX: CGFloat
        switch alignment {
        case _ where overflow:
            originX = 0
        case .center:
            originX = (bounds.width - textSize.width) / 2
        case .right:
            originX = bounds.width - textSize.width
        default:
            originX = startsAtTheRight ? bounds.width - textSize.width : 0
        }
        let originY = (bounds.height - textSize.height) / 2
        place(primaryLabel, textAt: NSPoint(x: 0, y: originY), size: textSize)
        place(trailingLabel, textAt: NSPoint(x: textSize.width + Self.gap, y: originY), size: textSize)
        scrollContainer.frame = NSRect(
            x: originX, y: 0, width: textSize.width * 2 + Self.gap, height: bounds.height
        )
        evaluateScrolling()
    }

    /// A title that fits starts where the window's language starts its lines:
    /// at the right in Arabic or Hebrew.
    private var startsAtTheRight: Bool {
        userInterfaceLayoutDirection == .rightToLeft
    }

    /// Puts a label where its text fills `size` from `origin`. A text field draws its text inside a margin its
    /// frame has to hold as well, so a frame the size of the text alone cuts the last letter off.
    private func place(_ label: NSTextField, textAt origin: NSPoint, size: NSSize) {
        label.frame = label.frame(forAlignmentRect: NSRect(origin: origin, size: size))
    }

    private var overflows: Bool {
        wholeTextSize.width - bounds.width > 1 && bounds.width > 0
    }

    private func evaluateScrolling() {
        let shouldScroll = overflows
            && isHovered
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        trailingLabel.isHidden = !shouldScroll
        guard shouldScroll else {
            stopScrolling()
            return
        }
        guard !isScrolling else { return }
        isScrolling = true
        let distance = wholeTextSize.width + Self.gap
        let animation = CABasicAnimation(keyPath: "transform.translation.x")
        animation.preferredFrameRateRange = MidgarFrameRate.drift.range()
        animation.fromValue = 0
        animation.toValue = -distance
        animation.duration = CFTimeInterval(distance / Self.pointsPerSecond) + 1.5
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.repeatCount = .infinity
        animation.beginTime = CACurrentMediaTime() + 0.35
        animation.fillMode = .backwards
        scrollContainer.layer?.add(animation, forKey: "marquee")
    }

    private func stopScrolling() {
        isScrolling = false
        trailingLabel.isHidden = true
        scrollContainer.layer?.removeAnimation(forKey: "marquee")
    }
}
