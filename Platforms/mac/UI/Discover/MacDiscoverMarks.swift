import AppKit
import FlaccyCore

/// Text of Discover's on the Mac, whose places are worked out by hand: every height is known before anything is drawn.
enum MacDiscoverText {

    /// What a text field keeps free on both sides of its words.
    static let inset: CGFloat = 2

    static func label(_ size: CGFloat, _ weight: NSFont.Weight = .regular, _ color: NSColor = .labelColor, lines: Int = 1) -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        if lines == 1 { label.lineBreakMode = .byTruncatingTail } else { label.wrap(atMost: lines) }
        return label
    }

    /// How tall one line of a font is.
    static func height(_ font: NSFont?) -> CGFloat {
        guard let font else { return 0 }
        return (font.ascender - font.descender + font.leading).rounded(.up)
    }

    /// How tall one line of a label's words is at this size. A label is asked, since a theme draws it in a face of its own.
    static func line(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> CGFloat {
        height(label(size, weight).font)
    }

    /// How tall `label` is when it is `width` wide.
    static func height(of label: NSTextField, in width: CGFloat) -> CGFloat {
        guard !label.isHidden, !label.stringValue.isEmpty, width > 0 else { return 0 }
        guard label.maximumNumberOfLines != 1, label.lineBreakMode == .byWordWrapping else { return height(label.font) }
        return label.sizeThatFits(NSSize(width: width + 2 * inset, height: .greatestFiniteMagnitude)).height.rounded(.up)
    }

    /// How wide the words of `label` are on one line.
    static func width(of label: NSTextField) -> CGFloat {
        label.isHidden ? 0 : label.intrinsicContentSize.width.rounded(.up)
    }
}

extension NSTextField {

    /// Puts the words' own edges at `x` and `x + width`, a text field standing a little wider than its words.
    func place(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        frame = NSRect(x: x - MacDiscoverText.inset, y: y, width: max(width, 0) + 2 * MacDiscoverText.inset, height: max(height, 0))
    }

    /// Draws one line of words at `size`, or as much smaller, down to four fifths of it, as `width` needs to hold them whole.
    /// The label itself is measured, since a theme draws it in a face of its own.
    func fit(_ width: CGFloat, size: CGFloat, weight: NSFont.Weight) {
        for smaller in stride(from: size, through: size * 0.8, by: -0.5) {
            font = .systemFont(ofSize: smaller, weight: weight)
            if intrinsicContentSize.width <= width + 2 * MacDiscoverText.inset { return }
        }
    }

    /// Says how an album moved in a ranking: places won in green, places lost in red, and a dot for a new one.
    func show(_ move: Discover.Move) {
        isHidden = move == .unsaid
        switch move {
        case .unsaid: stringValue = ""
        case .same: (stringValue, textColor) = ("\u{2013}", .tertiaryLabelColor)
        case .new: (stringValue, textColor) = ("\u{25CF}", .flaccyAccent)
        case .up(let places): (stringValue, textColor) = ("\u{25B2}\(places.formatted())", .discoverGain)
        case .down(let places): (stringValue, textColor) = ("\u{25BC}\(places.formatted())", .discoverLoss)
        }
    }
}

extension NSColor {

    /// Places won in a ranking: green, deep enough on a light page to read at the size of the mark.
    static let discoverGain = NSColor(name: nil) { @Sendable appearance in
        appearance.isDark ? .systemGreen : NSColor(srgbRed: 0, green: 0.36, blue: 0.12, alpha: 1)
    }

    /// Places lost in a ranking, and the month on a leaf of the calendar.
    static let discoverLoss = NSColor(name: nil) { @Sendable appearance in
        appearance.isDark ? .systemRed : NSColor(srgbRed: 0.7, green: 0.06, blue: 0.06, alpha: 1)
    }
}

/// What the critics gave an album out of 100, in a small dark capsule on its cover.
final class MacDiscoverScoreBadge: NSView {

    static let height: CGFloat = 20

    private static let star = NSImage(systemSymbolName: "star.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 8.5, weight: .bold).applying(.init(paletteColors: [.systemYellow])))
    private static let words: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .bold), .foregroundColor: NSColor.white,
    ]

    private var text = ""

    var score = 0 {
        didSet {
            guard score != oldValue else { return }
            isHidden = score == 0
            text = score.formatted()
            needsDisplay = true
        }
    }

    init() {
        super.init(frame: .zero)
        isHidden = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// How wide the capsule is around what it says.
    var width: CGFloat {
        score == 0 ? 0 : (text.size(withAttributes: Self.words).width + 26).rounded(.up)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.66).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        Self.star?.draw(in: NSRect(x: 6, y: (bounds.height - 10) / 2 + 0.5, width: 10.5, height: 10))
        let size = text.size(withAttributes: Self.words)
        text.draw(at: NSPoint(x: 19.5, y: (bounds.height - size.height) / 2), withAttributes: Self.words)
    }
}

/// The round button in a cover's corner or at the end of a line: it puts an album on the Wantlist or takes it off, plays
/// one the library has, and plays half a minute of one it does not.
final class MacDiscoverCornerButton: MacHomeInteractiveView {

    enum Job: Hashable {
        case want
        case wanted
        case held
        case play
        case hear
        case pause

        /// Whether it says how an album stands, which is drawn stronger than what can be done with it.
        var isAMark: Bool { self == .wanted || self == .held }

        init(_ place: Discover.Place) {
            self = switch place {
            case .owned: .play
            case .held: .held
            case .wanted: .wanted
            case .part, .none: .want
            }
        }

        var symbol: String {
            switch self {
            case .want: "plus"
            case .wanted: "checkmark"
            case .held: DiscoverCopy.heldSymbol
            case .play: "play.fill"
            case .hear: "headphones"
            case .pause: "pause.fill"
            }
        }

        var words: String {
            switch self {
            case .want: DiscoverCopy.want(false)
            case .wanted: DiscoverCopy.want(true)
            case .held: DiscoverCopy.own(true)
            case .play: DiscoverCopy.play
            case .hear: String(localized: "Play Preview")
            case .pause: String(localized: "Pause Preview")
            }
        }
    }

    static let side: CGFloat = 30

    private let icon = NSImageView()
    /// Whether it stands on the page itself and not on a cover, where it has to be seen over any picture.
    private let standsOnPage: Bool

    var job: Job {
        didSet { if job != oldValue { dress() } }
    }

    init(_ job: Job, standsOnPage: Bool = false) {
        self.job = job
        self.standsOnPage = standsOnPage
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        wantsLayer = true
        layer?.cornerRadius = Self.side / 2
        icon.imageScaling = .scaleNone
        icon.frame = bounds
        addSubview(icon)
        for part in [self, icon] { part.setAccessibilityElement(false) }
        dress()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func stateDidChange() { dress() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        dress()
    }

    private func dress() {
        icon.image = MacSymbolImage.configured(job.symbol, pointSize: 12.5, weight: .bold)
        toolTip = job.words
        let strength: CGFloat = isPressed ? 1 : isHovered ? 0.85 : 0
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if job.isAMark {
                layer?.backgroundColor = (standsOnPage ? NSColor.labelColor : .white).withAlphaComponent(isPressed ? 0.75 : 0.96).cgColor
                icon.contentTintColor = standsOnPage ? .flaccyWindowBackground : .black
            } else if standsOnPage {
                layer?.backgroundColor = MacColors.fill(0.1 + 0.14 * strength, light: 0.07 + 0.1 * strength).cgColor
                icon.contentTintColor = .labelColor
            } else {
                layer?.backgroundColor = NSColor.black.withAlphaComponent(0.6 + 0.3 * strength).cgColor
                icon.contentTintColor = .white
            }
        }
    }
}
