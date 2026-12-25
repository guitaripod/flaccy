import AppKit
import FlaccyCore

/// A capsule on a dark page: filled white for the one thing to do first, quiet for what comes after it.
final class MacDiscoverCapsuleButton: MacDiscoverTile {

    static let height: CGFloat = 36
    private static let iconSide: CGFloat = 16

    private let icon = NSImageView()
    private let label = MacDiscoverText.label(13.5, .semibold)
    private let isFilled: Bool

    init(isFilled: Bool) {
        self.isFilled = isFilled
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Self.height / 2
        icon.imageScaling = .scaleNone
        addSubview(icon)
        addSubview(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        for part in [icon, label] { part.setAccessibilityElement(false) }
        stateDidChange()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var ringRadius: CGFloat { Self.height / 2 }

    /// Says `title` beside `symbol`; `spoken` is what VoiceOver says when that is more.
    func show(_ title: String, _ symbol: String, spoken: String? = nil) {
        label.stringValue = title
        icon.image = MacSymbolImage.configured(symbol, pointSize: 12.5, weight: .bold)
        setAccessibilityLabel(spoken ?? title)
        needsLayout = true
    }

    /// How wide the capsule is around its words.
    var width: CGFloat {
        15 + Self.iconSide + 6 + MacDiscoverText.width(of: label) + 17
    }

    override func layout() {
        super.layout()
        let isReversed = userInterfaceLayoutDirection == .rightToLeft
        let words = MacDiscoverText.width(of: label)
        let tall = MacDiscoverText.height(label.font)
        icon.frame = NSRect(x: isReversed ? bounds.width - 15 - Self.iconSide : 15, y: (bounds.height - Self.iconSide) / 2, width: Self.iconSide, height: Self.iconSide)
        label.place(x: isReversed ? 17 : 15 + Self.iconSide + 6, y: (bounds.height - tall) / 2, width: words, height: tall)
    }

    override func stateDidChange() {
        let strength: CGFloat = isPressed ? 1 : isHovered ? 0.6 : 0
        layer?.backgroundColor = NSColor.white.withAlphaComponent(isFilled ? 1 - 0.24 * strength : 0.18 + 0.16 * strength).cgColor
        label.textColor = isFilled ? .black : .white
        icon.contentTintColor = isFilled ? .black : .white
    }
}

/// Plays half a minute and shows how much of it has been heard, by a ring that closes around its symbol.
final class MacDiscoverPreviewButton: MacDiscoverTile {

    static let side: CGFloat = MacDiscoverCapsuleButton.height

    private let icon = NSImageView()
    private let track = CAShapeLayer()
    private let ringShape = CAShapeLayer()
    private var link: CADisplayLink?

    var isPlaying = false {
        didSet {
            guard isPlaying != oldValue else { return }
            dress()
            follow()
        }
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        wantsLayer = true
        layer?.cornerRadius = Self.side / 2
        icon.imageScaling = .scaleNone
        icon.contentTintColor = .white
        icon.setAccessibilityElement(false)
        addSubview(icon)
        for shape in [track, ringShape] {
            shape.fillColor = nil
            shape.lineWidth = 2.5
            shape.lineCap = .round
            shape.isHidden = true
            layer?.addSublayer(shape)
        }
        track.strokeColor = NSColor.white.withAlphaComponent(0.25).cgColor
        ringShape.strokeColor = NSColor.white.cgColor
        ringShape.strokeEnd = 0
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        dress()
        stateDidChange()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var ringRadius: CGFloat { Self.side / 2 }

    override func layout() {
        super.layout()
        icon.frame = bounds
        let path = CGMutablePath()
        path.addArc(
            center: CGPoint(x: bounds.midX, y: bounds.midY), radius: min(bounds.width, bounds.height) / 2 - 2.5,
            startAngle: .pi / 2, endAngle: -1.5 * .pi, clockwise: true
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for shape in [track, ringShape] {
            shape.frame = bounds
            shape.path = path
        }
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        follow()
    }

    override func stateDidChange() {
        layer?.backgroundColor = NSColor.white.withAlphaComponent(isPressed ? 0.34 : isHovered ? 0.28 : 0.18).cgColor
    }

    private func dress() {
        let job: MacDiscoverCornerButton.Job = isPlaying ? .pause : .hear
        icon.image = MacSymbolImage.configured(isPlaying ? "pause.fill" : "play.fill", pointSize: 12.5, weight: .bold)
        toolTip = job.words
        setAccessibilityLabel(job.words)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for shape in [track, ringShape] { shape.isHidden = !isPlaying }
        CATransaction.commit()
    }

    /// Follows the clip while it plays on screen, a few times a second.
    private func follow() {
        guard isPlaying, window != nil else {
            link?.invalidate()
            link = nil
            return
        }
        guard link == nil else { return }
        let link = displayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 15)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ringShape.strokeEnd = PreviewPlayer.shared.progress
        CATransaction.commit()
    }
}

/// What can be done with an album, side by side: put it on the Wantlist or play it, get it, and hear half a minute of each
/// of its songs.
final class MacDiscoverActionRow: NSView {

    static let height = MacDiscoverCapsuleButton.height
    private static let gap: CGFloat = 8

    private let main = MacDiscoverCapsuleButton(isFilled: true)
    private let get = MacDiscoverCapsuleButton(isFilled: false)
    private let preview = MacDiscoverPreviewButton()

    var onMain: (() -> Void)? {
        get { main.onClick }
        set { main.onClick = newValue }
    }
    var onGet: ((NSView) -> Void)?
    var onPreview: (() -> Void)? {
        get { preview.onClick }
        set { preview.onClick = newValue }
    }

    init() {
        super.init(frame: .zero)
        get.show(DiscoverCopy.getIt, "arrow.down.to.line")
        get.onClick = { [weak self] in
            guard let self else { return }
            onGet?(get)
        }
        for button in [main, get, preview] { addSubview(button) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Its buttons keep their clicks and the room between them belongs to what is behind.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    private var shown: [(view: NSView, width: CGFloat)] {
        let all: [(view: NSView, width: CGFloat)] = [(main, main.width), (get, get.width), (preview, MacDiscoverPreviewButton.side)]
        return all.filter { !$0.view.isHidden }
    }

    /// How wide the buttons are together.
    var width: CGFloat {
        let shown = shown
        return shown.map(\.width).reduce(0, +) + Self.gap * CGFloat(max(shown.count - 1, 0))
    }

    override func layout() {
        super.layout()
        let isReversed = userInterfaceLayoutDirection == .rightToLeft
        var x: CGFloat = 0
        for (view, width) in shown {
            view.frame = NSRect(x: isReversed ? bounds.width - x - width : x, y: 0, width: width, height: Self.height)
            x += width + Self.gap
        }
    }

    #if DEBUG
    /// Presses Get It, for a capture.
    func demoGet() { get.onClick?() }
    #endif

    /// Offers what can be done with an album: to play one the library has, and to want, get or hear one it has not. `canGet`
    /// keeps Get It beside one it has, for a copy that lacks songs or is a lossy one.
    func show(_ place: Discover.Place, canPreview: Bool, isPreviewing: Bool, canGet: Bool = false) {
        let isWanted = place == .wanted
        if place == .owned {
            main.show(DiscoverCopy.play, "play.fill")
        } else {
            main.show(DiscoverCopy.wantlistButton, isWanted ? "checkmark" : "plus", spoken: DiscoverCopy.want(isWanted))
        }
        main.toolTip = place == .owned ? DiscoverCopy.play : DiscoverCopy.want(isWanted)
        get.isHidden = place == .owned && !canGet
        preview.isHidden = !canPreview || place == .owned
        preview.isPlaying = isPreviewing
        needsLayout = true
    }
}

/// The critics' score with a star, and how many reviews it stands on, for the head of a page and today's album.
final class MacDiscoverScoreView: NSView {

    private let star = NSImageView()
    private let number = MacDiscoverText.label(30, .bold, .white)
    private let reviews = MacDiscoverText.label(12, .medium, .white.withAlphaComponent(0.62))
    /// Whether it stands at the trailing edge of what it is in.
    private let isTrailing: Bool

    init(isTrailing: Bool = false) {
        self.isTrailing = isTrailing
        super.init(frame: .zero)
        number.font = .monospacedDigitSystemFont(ofSize: 30, weight: .bold)
        star.image = MacSymbolImage.configured("star.fill", pointSize: 19, weight: .bold)
        star.contentTintColor = .systemYellow
        star.imageScaling = .scaleNone
        for view in [star, number, reviews] { addSubview(view) }
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        for part in [star, number, reviews] { part.setAccessibilityElement(false) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    static let height: CGFloat = MacDiscoverText.height(.monospacedDigitSystemFont(ofSize: 30, weight: .bold)) + MacDiscoverText.height(.systemFont(ofSize: 12)) - 2

    var width: CGFloat {
        isHidden ? 0 : max(24 + MacDiscoverText.width(of: number), MacDiscoverText.width(of: reviews))
    }

    override func layout() {
        super.layout()
        let isAtTheRight = isTrailing != (userInterfaceLayoutDirection == .rightToLeft)
        let digits = MacDiscoverText.width(of: number)
        let tall = MacDiscoverText.height(number.font)
        let start = isAtTheRight ? bounds.width - 24 - digits : 0
        star.frame = NSRect(x: start, y: 0, width: 22, height: tall)
        number.place(x: start + 24, y: 0, width: digits, height: tall)
        let words = MacDiscoverText.width(of: reviews)
        reviews.place(x: isAtTheRight ? bounds.width - words : 0, y: tall - 2, width: words, height: MacDiscoverText.height(reviews.font))
    }

    func show(_ score: Int, reviews count: String) {
        isHidden = score == 0
        number.stringValue = score.formatted()
        reviews.stringValue = count
        setAccessibilityLabel([String(localized: "critics \(score) out of 100"), count].filter { !$0.isEmpty }.joined(separator: ", "))
        needsLayout = true
    }
}
