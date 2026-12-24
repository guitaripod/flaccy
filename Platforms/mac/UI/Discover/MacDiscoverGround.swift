import AppKit
import FlaccyCore

/// What today's album stands on, on the Mac: its own cover in a blur, darkened for white words to be read on it, over the
/// colour the cover is mostly in until it has come.
final class MacDiscoverGround: NSView {

    /// How far the blur reaches past the card, whose edges would show that it ends.
    private static let over: CGFloat = 40

    /// A cover in its blur, and how light that came out.
    private struct Blurred: Sendable {
        var image: CGImage
        var light: Double
    }

    private let wash = CALayer()
    private let shade = CAGradientLayer()
    private var blurring: Task<Void, Never>?

    /// Whether the pointer is over the card, which then lets more of the cover through.
    var isLit = false {
        didSet { shade.opacity = isLit ? 0.86 : 1 }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        wash.contentsGravity = .resizeAspectFill
        darken(for: 0)
        for part in [wash, shade] { layer?.addSublayer(part) }
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    isolated deinit { blurring?.cancel() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wash.frame = bounds.insetBy(dx: -Self.over, dy: -Self.over)
        shade.frame = bounds
        CATransaction.commit()
    }

    /// Takes on the colour of a cover, as the catalogue writes it, and lets go of the picture of another.
    func show(_ colour: UInt32, isAnother: Bool) {
        layer?.backgroundColor = (colour == 0 ? NSColor.darkGray : NSColor(cover: colour)).cgColor
        guard isAnother else { return }
        blurring?.cancel()
        wash.contents = nil
        darken(for: CoverLight.of(colour))
    }

    /// Lays as much black over the cover's colours as they are light, and always more at the foot.
    private func darken(for light: Double) {
        let needed = Discover.Wash.shade(light)
        shade.colors = [0.3, 0.6].map { NSColor.black.withAlphaComponent(max($0, needed)).cgColor }
    }

    /// Lays a cover, blurred, behind the words. It is made once for a cover, away from the main thread.
    func take(_ cover: CGImage) {
        blurring?.cancel()
        blurring = Task { [weak self] in
            guard let blurred = await Self.blurred(cover), !Task.isCancelled, let self else { return }
            darken(for: blurred.light)
            fadeIn(blurred.image)
        }
    }

    private func fadeIn(_ blurred: CGImage) {
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.35
        wash.add(fade, forKey: "wash")
        wash.contents = blurred
    }

    @concurrent
    nonisolated private static func blurred(_ cover: CGImage) async -> Blurred? {
        MacCoverWash.of(cover).map { Blurred(image: $0, light: CoverLight.of($0)) }
    }
}
