import AppKit
import FlaccyCore
import MidgarCore

/// Shows one moment of the floating lyrics after another. It draws only while something moves, and its buttons show only under
/// the pointer.
final class MacFloatingLyricsView: NSView {

    var onClose: (() -> Void)?
    var onOpen: (() -> Void)?
    /// Called when a move has ended and nothing needs drawing until the next one.
    var onStill: (() -> Void)?
    var position: () -> TimeInterval = { 0 }

    private static let corner: CGFloat = 14

    private let ground = CALayer()
    private let words = CALayer()
    private let bar = NSStackView()
    private let playButton = NSButton()
    private var painter: FloatingLyricsPainter?
    private var film: FloatingLyricsFilm?
    private var drawn: FloatingLyricsTimeline.Moment?
    private var link: CADisplayLink?
    private var plays = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = Self.corner
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        for sublayer in [ground, words] {
            sublayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "opacity": NSNull()]
            layer?.addSublayer(sublayer)
        }
        words.shadowColor = .black
        words.shadowOffset = .zero
        words.shadowRadius = 5
        buildBar()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(FloatingLyricsCopy.title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityValue() -> Any? {
        guard let film else { return nil }
        guard case .words(let primary, _) = film.timeline.moment(at: position()).now, let lines = film.timeline.document?.lines, lines.indices.contains(primary)
        else { return [film.title, film.artist].joined(separator: ", ") }
        return lines[primary].text
    }

    func setGround(_ share: Double) {
        ground.opacity = Float(share)
        words.shadowOpacity = share < 0.75 ? 0.9 : 0
    }

    func show(_ film: FloatingLyricsFilm, plays: Bool) {
        if film.id != self.film?.id {
            self.film = film
            painter = nil
        }
        if plays != self.plays || playButton.image == nil {
            self.plays = plays
            playButton.image = NSImage(systemSymbolName: plays ? "pause.fill" : "play.fill", accessibilityDescription: plays ? String(localized: "Pause") : String(localized: "Play"))
        }
        draw()
    }

    override func layout() {
        super.layout()
        ground.frame = bounds
        words.frame = bounds
        painter = nil
        draw()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        painter = nil
        draw()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopLink() }
    }

    private var pixels: CGFloat { window?.backingScaleFactor ?? 2 }

    private func draw() {
        guard let film, bounds.width > 1, bounds.height > 1 else { return }
        if painter == nil {
            let width = CGFloat(FloatingLyricsLayout.width)
            painter = FloatingLyricsPainter(film, height: width * bounds.height / bounds.width, scale: bounds.width * pixels / width)
            ground.contents = painter?.ground
            drawn = nil
        }
        let moment = film.timeline.moment(at: position())
        moment.moves && plays ? startLink() : stopLink()
        guard moment != drawn else { return }
        drawn = moment
        paint(moment)
    }

    private func paint(_ moment: FloatingLyricsTimeline.Moment) {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: Int((bounds.width * pixels).rounded()), height: Int((bounds.height * pixels).rounded()), bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return }
        painter?.paint(moment, in: context, withGround: false)
        words.contents = context.makeImage()
    }

    private func startLink() {
        guard link == nil else { return }
        let made = displayLink(target: self, selector: #selector(step))
        made.preferredFrameRateRange = MidgarFrameRate.drift.range(on: self)
        made.add(to: .main, forMode: .common)
        link = made
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    @objc private func step() {
        draw()
        if link == nil { onStill?() }
    }
}

extension MacFloatingLyricsView {

    private func buildBar() {
        let close = Self.button("xmark", label: String(localized: "Close"))
        close.target = self
        close.action = #selector(closePressed)
        let open = Self.button("macwindow", label: String(localized: "Open Flaccy"))
        open.target = self
        open.action = #selector(openPressed)
        Self.dress(playButton)
        playButton.target = self
        playButton.action = #selector(playPressed)
        [close, playButton, open].forEach(bar.addArrangedSubview)
        bar.spacing = 6
        bar.alphaValue = 0
        bar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            bar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    private static func button(_ symbol: String, label: String) -> NSButton {
        let button = NSButton()
        dress(button)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        button.toolTip = label
        return button
    }

    private static func dress(_ button: NSButton) {
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.symbolConfiguration = .init(pointSize: 11, weight: .bold)
        button.contentTintColor = .white
        button.wantsLayer = true
        button.layer?.backgroundColor = CGColor(gray: 0, alpha: 0.6)
        button.layer?.cornerRadius = 12
        button.refusesFirstResponder = true
        button.widthAnchor.constraint(equalToConstant: 24).isActive = true
        button.heightAnchor.constraint(equalToConstant: 24).isActive = true
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseEntered(with event: NSEvent) { showBar(true) }

    override func mouseExited(with event: NSEvent) { showBar(false) }

    func showBar(_ shows: Bool) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            bar.animator().alphaValue = shows ? 1 : 0
        }
    }

    override func mouseUp(with event: NSEvent) {
        if event.clickCount == 2 { onOpen?() } else { super.mouseUp(with: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let away = menu.addItem(withTitle: FloatingLyricsCopy.opensWhenLeaving, action: #selector(toggleOpensWhenLeaving), keyEquivalent: "")
        away.state = FloatingLyricsSetting.opensWhenLeaving ? .on : .off
        let clicks = menu.addItem(withTitle: FloatingLyricsCopy.letsClicksThrough, action: #selector(toggleLetsClicksThrough), keyEquivalent: "")
        clicks.state = FloatingLyricsSetting.letsClicksThrough ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Close"), action: #selector(closePressed), keyEquivalent: "")
        menu.items.forEach { $0.target = self }
        return menu
    }

    @objc private func toggleOpensWhenLeaving() { FloatingLyricsSetting.opensWhenLeaving.toggle() }

    @objc private func toggleLetsClicksThrough() { FloatingLyricsSetting.letsClicksThrough.toggle() }

    @objc private func closePressed() { onClose?() }

    @objc private func openPressed() { onOpen?() }

    @objc private func playPressed() {
        if !PreviewPlayer.shared.obey(.toggle) { AudioPlayer.shared.togglePlayPause() }
    }
}
