import AppKit
import FlaccyCore

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// What the panel needs from each row of lyrics, whether it is a sung line or
/// an instrumental stretch.
protocol LyricRowView: NSView {
    var onClick: (() -> Void)? { get set }
    var contextMenuProvider: (() -> NSMenu?)? { get set }
    func setCurrent(_ current: Bool, reduceMotion: Bool)
    func show(_ line: LyricsLine, time: TimeInterval)
    func clearProgress()
    func setTextSize(_ size: CGFloat)
}

extension LyricRowView {

    /// Makes the row one button called `words`, as on the iPhone: a press plays the song from there.
    func speakAsLine(_ words: String) {
        speak(as: .button, words)
        setAccessibilityHelp(String(localized: "Plays from this line"))
    }

    func speak(current: Bool) {
        setAccessibilityValue(current ? String(localized: "Current line") : nil)
    }
}

/// Draws the line being sung with the sung part in one colour and the rest in
/// another, the edge following the words. It sits over the line's label, and
/// `LyricWipeLayout.bleed` past it on every side, while a line with timed words
/// is current, and is hidden otherwise.
private final class LyricWipeView: NSView {

    private var layoutCache: LyricWipeLayout?
    private var picture: LyricWipePicture?
    private var edge: LyricWipeEdge = .nothing
    private var text = ""
    private var words: [LyricsWord] = []
    private var font = NSFont.systemFont(ofSize: 17, weight: .bold)

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(text: String, words: [LyricsWord], font: NSFont) {
        self.text = text
        self.words = words
        self.font = font
        forget()
        edge = .nothing
    }

    /// Moves the edge to a clock position, or hides the view for `nil`.
    func show(_ progress: LyricsLineProgress?) {
        guard let progress, !words.isEmpty else {
            isHidden = true
            return
        }
        guard let layout = currentLayout() else { return }
        let next = layout.edge(for: progress)
        if isHidden || next != edge {
            edge = next
            isHidden = false
            picture?.show(edge)
        }
    }

    override func layout() {
        super.layout()
        guard let layoutCache, !layoutCache.fits(line.size) else { return }
        repaint()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        repaint()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        repaint()
    }

    private func repaint() {
        forget()
        if !isHidden, currentLayout() != nil { picture?.show(edge) }
    }

    private func forget() {
        picture?.layer.removeFromSuperlayer()
        picture = nil
        layoutCache = nil
    }

    /// The label's text in this view.
    private var line: CGRect {
        bounds.insetBy(dx: LyricWipeLayout.bleed, dy: LyricWipeLayout.bleed)
    }

    /// The label's own colour lets a little of the backdrop through, so what is still to be sung takes more of it than on
    /// the iPhone to stand as bright.
    private static let unsung: CGFloat = 0.47

    private func currentLayout() -> LyricWipeLayout? {
        if let layoutCache { return layoutCache }
        guard bounds.width > LyricWipeLayout.bleed * 2 + 1 else { return nil }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let built = LyricWipeLayout(text: text, words: words, font: font, size: line.size, color: .labelColor)
            let picture = LyricWipePicture(built, scale: window?.backingScaleFactor ?? 2, unsung: Self.unsung)
            picture.layer.frame = line
            layer?.addSublayer(picture.layer)
            layoutCache = built
            self.picture = picture
        }
        return layoutCache
    }
}

/// One clickable lyric line; current-line emphasis animates alpha and a
/// leading-anchored scale, and a line with timed words fills as it is sung.
final class LyricLineView: NSView, LyricRowView {

    var onClick: (() -> Void)?
    var contextMenuProvider: (() -> NSMenu?)?

    private let line: LyricsLine
    private let label = NSTextField(wrappingLabelWithString: "")
    private let wipeView = LyricWipeView()
    private var scale: CGFloat = 1

    init(line: LyricsLine) {
        self.line = line
        super.init(frame: .zero)
        wantsLayer = true
        label.stringValue = line.text
        label.textColor = .labelColor
        label.isSelectable = false
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        addSubview(wipeView)
        setTextSize(17)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor),
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        let click = NSClickGestureRecognizer(target: self, action: #selector(clicked))
        addGestureRecognizer(click)
        speakAsLine(line.text)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let textRect = (label.cell?.titleRect(forBounds: label.bounds) ?? label.bounds).insetBy(dx: Self.cellPadding, dy: 0)
        wipeView.frame = CGRect(
            x: label.frame.minX + textRect.minX, y: label.frame.minY,
            width: textRect.width, height: label.frame.height
        ).insetBy(dx: -LyricWipeLayout.bleed, dy: -LyricWipeLayout.bleed)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pose()
        CATransaction.commit()
    }

    func setCurrent(_ current: Bool, reduceMotion: Bool) {
        alphaValue = current ? 1 : 0.35
        speak(current: current)
        let next: CGFloat = current || reduceMotion ? 1 : Self.restScale
        guard next != scale else { return }
        scale = next
        pose()
    }

    /// How far in from its bounds a text field sets its words.
    private static let cellPadding: CGFloat = 2
    private static let restScale: CGFloat = 0.86

    /// Draws the line at its scale from the middle of its leading edge, wherever AppKit has the layer's anchor.
    private func pose() {
        guard let layer else { return }
        let anchor = layer.anchorPoint
        let held = CGPoint(x: userInterfaceLayoutDirection == .rightToLeft ? bounds.width : 0, y: bounds.height / 2)
        let offset = CGPoint(x: held.x - anchor.x * bounds.width, y: held.y - anchor.y * bounds.height)
        layer.setAffineTransform(
            CGAffineTransform(translationX: offset.x * (1 - scale), y: offset.y * (1 - scale)).scaledBy(x: scale, y: scale)
        )
    }

    func setTextSize(_ size: CGFloat) {
        let font = NSFont.systemFont(ofSize: line.background ? (size * 0.88).rounded() : size, weight: line.background ? .semibold : .bold)
        guard label.font != font else { return }
        label.font = font
        wipeView.configure(text: line.text, words: line.words, font: font)
        needsLayout = true
    }

    func show(_ line: LyricsLine, time: TimeInterval) {
        wipeView.show(line.progress(at: time))
        label.isHidden = !wipeView.isHidden
    }

    func clearProgress() {
        wipeView.show(nil)
        label.isHidden = false
    }

    @objc private func clicked() {
        onClick?()
    }

    override func accessibilityPerformPress() -> Bool {
        press { [weak self] in self?.onClick?() }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        contextMenuProvider?() ?? super.menu(for: event)
    }
}

/// An instrumental stretch: three beats that light one after another across
/// the gap, so a pause in the singing reads as part of the song.
final class InterludeLineView: NSView, LyricRowView {

    var onClick: (() -> Void)?
    var contextMenuProvider: (() -> NSMenu?)?

    private let beats: [NSView] = (0..<LyricsDocument.interludeBeats).map { _ in
        let beat = NSView()
        beat.wantsLayer = true
        beat.layer?.themedCornerRadius = 4
        beat.layer?.backgroundColor = NSColor.flaccyLabel.cgColor
        beat.alphaValue = InterludeLineView.unlitAlpha
        return beat
    }
    private static let unlitAlpha: CGFloat = 0.25
    private var beatSizes: [NSLayoutConstraint] = []

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        let stack = NSStackView(views: beats)
        stack.orientation = .horizontal
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
        ])
        beatSizes = beats.flatMap { [$0.widthAnchor.constraint(equalToConstant: 8), $0.heightAnchor.constraint(equalToConstant: 8)] }
        NSLayoutConstraint.activate(beatSizes)
        let click = NSClickGestureRecognizer(target: self, action: #selector(clicked))
        addGestureRecognizer(click)
        speakAsLine(String(localized: "Instrumental"))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setCurrent(_ current: Bool, reduceMotion: Bool) {
        alphaValue = current ? 1 : 0.35
        speak(current: current)
    }

    func show(_ line: LyricsLine, time: TimeInterval) {
        let lit = line.litBeats(at: time)
        for (index, beat) in beats.enumerated() {
            let target = index < lit ? 1 : Self.unlitAlpha
            guard beat.alphaValue != target else { continue }
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                beat.alphaValue = target
            } else {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.26
                    beat.animator().alphaValue = target
                }
            }
        }
    }

    func setTextSize(_ size: CGFloat) {
        let side = (size * 0.46).rounded()
        for constraint in beatSizes { constraint.constant = side }
        for beat in beats { beat.layer?.themedCornerRadius = side / 2 }
    }

    func clearProgress() {
        for beat in beats { beat.alphaValue = Self.unlitAlpha }
    }

    @objc private func clicked() {
        onClick?()
    }

    override func accessibilityPerformPress() -> Bool {
        press { [weak self] in self?.onClick?() }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        contextMenuProvider?() ?? super.menu(for: event)
    }
}
