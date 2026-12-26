import AppKit
import FlaccyCore
import MidgarCore

/// The stage of the full-window player: the cover's column and the panels beside it, framed by `PlayerStage` so that
/// opening one costs a single layout. Lyrics and the queue run on under the controls to the foot of the window, and
/// what stands in the foot is theirs to fade; the cover and Behind the Song end above it. A closed panel keeps the
/// frame it would open at, so it is laid out before it is asked for.
final class PlayerColumnsView: NSView {

    struct Parts {
        let lyrics: NSView
        let cover: NSView
        let notes: NSView
        let queue: NSView
    }

    let parts: Parts
    var lyricsOpen = false
    var notesOpen = false
    var queueOpen = false
    var isSwapped = false
    /// How much of the foot the controls take while they show.
    var footRoom: CGFloat = 0
    /// The panel on its way out, which keeps the place it had until it is gone.
    var leaving: NSView?

    init(parts: Parts) {
        self.parts = parts
        super.init(frame: .zero)
        for part in [parts.lyrics, parts.cover, parts.notes, parts.queue] { addSubview(part) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    override func layout() {
        let columns = arrangement(lyrics: lyricsOpen, notes: notesOpen, queue: queueOpen)
        place(parts.cover, columns.cover, aboveFoot: true)
        place(parts.lyrics, columns.lyrics ?? arrangement(lyrics: true, notes: notesOpen, queue: queueOpen).lyrics)
        place(parts.queue, columns.queue ?? arrangement(lyrics: lyricsOpen, notes: notesOpen, queue: true).queue)
        place(parts.notes, columns.notes ?? arrangement(lyrics: lyricsOpen, notes: true, queue: queueOpen).notes, aboveFoot: true)
        super.layout()
    }

    /// Whether `column` stands before the cover, which is the way it comes from and leaves by.
    func isLeading(_ column: NSView) -> Bool {
        (column === parts.lyrics) != isSwapped
    }

    /// How wide the cover's column is with what is open now, before it has been laid out.
    var coverWidth: CGFloat {
        arrangement(lyrics: lyricsOpen, notes: notesOpen, queue: queueOpen).cover.width
    }

    private func arrangement(lyrics: Bool, notes: Bool, queue: Bool) -> PlayerStage.Columns {
        PlayerStage.columns(width: bounds.width, lyrics: lyrics, notes: notes, queue: queue, swapped: isSwapped)
    }

    private func place(_ part: NSView, _ span: PlayerStage.Span?, aboveFoot: Bool = false) {
        guard let span, part !== leaving else { return }
        let x = userInterfaceLayoutDirection == .rightToLeft ? bounds.width - span.end : span.x
        let height = max(bounds.height - (aboveFoot ? footRoom : 0), 0)
        let frame = backingAlignedRect(NSRect(x: x, y: 0, width: span.width, height: height), options: .alignAllEdgesNearest)
        if part.frame != frame { part.frame = frame }
    }
}

/// What a panel on the player's stage shows through: solid in the middle, fading at its top and where the controls
/// stand over its foot. Built of layers, so the foot falls away with the controls in the same animation.
final class PlayerEdgeMask {

    static let topFade: CGFloat = 24
    static let footFade: CGFloat = 44

    let layer = CALayer()
    private let top = CALayer()
    private let middle = CALayer()
    private let foot = CAGradientLayer()

    init() {
        middle.backgroundColor = .black
        foot.colors = [CGColor.black, CGColor(gray: 0, alpha: 0.45), CGColor(gray: 0, alpha: 0)]
        foot.locations = [0, 0.5, 1]
        foot.startPoint = CGPoint(x: 0.5, y: 0)
        foot.endPoint = CGPoint(x: 0.5, y: 1)
        for part in [top, middle, foot] { layer.addSublayer(part) }
        setTop(nil)
    }

    /// The picture of the top strip, where buttons in its corner ask for more than a plain fade.
    func setTop(_ picture: CGImage?) {
        top.contents = picture ?? LyricsEdgeFade(size: CGSize(width: 8, height: 1_000), buttons: nil).mask(strip: Self.topFade)
    }

    /// Fits the mask to a panel whose foot is covered for `covered` points, in the time the surrounding animation takes
    /// when `animated`, and at once otherwise.
    func fit(_ size: CGSize, strip: CGFloat = topFade, covered: CGFloat, animated: Bool = false) {
        guard size.width > 1, size.height > 1 else { return }
        let floor = max(size.height - max(covered, 0), 1)
        let head = min(strip, floor)
        let tail = min(Self.footFade, floor - head)
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(PlayerMotion.chrome)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        layer.frame = CGRect(origin: .zero, size: size)
        top.frame = CGRect(x: 0, y: 0, width: size.width, height: head)
        middle.frame = CGRect(x: 0, y: head, width: size.width, height: max(floor - tail - head, 0))
        foot.frame = CGRect(x: 0, y: floor - tail, width: size.width, height: tail)
        CATransaction.commit()
    }
}

/// The moves of the player's stage, run by the window server so none of them waits for the main thread.
@MainActor
enum PlayerMotion {

    /// How long the controls take to leave and to come back.
    static let chrome: TimeInterval = 0.45

    static var isReduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// A spring without a bounce over `value`'s way to nothing, added to whatever the layer has already, so a move that
    /// changes its mind halfway carries on from where it is.
    static func settle(_ layer: CALayer, _ keyPath: String, from value: Any, to end: Any, velocity: CGFloat = 0) {
        let spring = CASpringAnimation(keyPath: keyPath)
        spring.mass = 1
        spring.stiffness = 210
        spring.damping = 29
        spring.initialVelocity = velocity
        spring.fromValue = value
        spring.toValue = end
        spring.isAdditive = true
        spring.duration = spring.settlingDuration
        spring.preferredFrameRateRange = MidgarFrameRate.motion.range()
        layer.add(spring, forKey: "flaccy.stage.\(keyPath).\(CACurrentMediaTime())")
    }

    static func slide(
        _ layer: CALayer, _ keyPath: String, from start: CGFloat, to end: CGFloat, duration: TimeInterval, timing: CAMediaTimingFunctionName
    ) {
        let slide = CABasicAnimation(keyPath: keyPath)
        slide.fromValue = start
        slide.toValue = end
        slide.duration = duration
        slide.timingFunction = CAMediaTimingFunction(name: timing)
        slide.preferredFrameRateRange = MidgarFrameRate.motion.range()
        layer.add(slide, forKey: "flaccy.stage.slide")
    }

    static func fade(_ layer: CALayer, from start: Float, to end: Float, duration: TimeInterval) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = start
        fade.toValue = end
        fade.duration = duration
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        fade.preferredFrameRateRange = MidgarFrameRate.motion.range()
        layer.add(fade, forKey: "flaccy.stage.opacity")
    }
}
