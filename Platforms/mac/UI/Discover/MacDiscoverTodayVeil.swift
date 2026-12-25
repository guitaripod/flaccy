import AppKit
import FlaccyCore

/// The outline of today's album in soft blocks: its cover, its name, its story and its buttons, each where the card will have
/// them. It lies on the card itself until what the card says is there, so the words come in once.
final class MacDiscoverTodayVeil: NSView {

    private let isLarge: Bool
    private let tint: () -> NSColor
    private var blocks: [CALayer] = []
    private var drawn = CGSize.zero

    init(isLarge: Bool, tint: @escaping () -> NSColor) {
        self.isLarge = isLarge
        self.tint = tint
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
    }

    override func layout() {
        super.layout()
        guard bounds.size != drawn, bounds.width > 0 else { return }
        drawn = bounds.size
        blocks.forEach { $0.removeFromSuperlayer() }
        let isReversed = userInterfaceLayoutDirection == .rightToLeft
        blocks = MacDiscoverTodayView.outline(in: bounds.size, isLarge: isLarge).map { part in
            var frame = part.frame
            if isReversed { frame.origin.x = bounds.width - frame.maxX }
            let block = CALayer()
            block.frame = frame
            block.cornerRadius = part.radius
            block.cornerCurve = .continuous
            layer?.addSublayer(block)
            return block
        }
        paint()
        DiscoverBreath.begin(in: blocks)
    }

    private func paint() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for block in blocks { block.backgroundColor = tint().cgColor }
        }
        CATransaction.commit()
    }
}

/// Where the top of Discover's page will stand, while the catalogue it is picked from is still on its way: the outline of
/// today's album and, on a stage, the places of the lists beside it.
final class MacDiscoverWaitingView: NSView {

    private var veil: MacDiscoverTodayVeil?
    private var places: [CALayer] = []
    private var front: Discover.Front?
    private var drawn = CGSize.zero

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(String(localized: "Getting the catalog. Today's Album is picked from it."))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ front: Discover.Front) {
        guard front != self.front else { return }
        self.front = front
        drawn = .zero
        needsLayout = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
    }

    override func layout() {
        super.layout()
        guard let front, bounds.size != drawn, bounds.width > 0 else { return }
        drawn = bounds.size
        veil?.removeFromSuperview()
        places.forEach { $0.removeFromSuperlayer() }
        let isReversed = userInterfaceLayoutDirection == .rightToLeft
        let width = front.hasStage ? min(front.today, bounds.width) : bounds.width
        let card = MacDiscoverTodayVeil(isLarge: front.hasStage) { MacColors.fill(0.08, light: 0.06) }
        card.frame = CGRect(x: isReversed ? bounds.width - width : 0, y: 0, width: width, height: bounds.height)
        card.layer?.cornerRadius = ThemeShape.radius(MacDiscoverTodayView.radius)
        card.layer?.cornerCurve = .continuous
        addSubview(card)
        veil = card
        places = (0..<(front.hasStage ? front.lists : 0)).flatMap { list in
            (0..<front.places).map { place in
                let x = front.today + front.gap + CGFloat(list) * (front.list + front.gap)
                let block = CALayer()
                block.frame = CGRect(
                    x: isReversed ? bounds.width - x - front.list : x, y: 44 + Discover.Board.placeHeight * CGFloat(place), width: front.list,
                    height: Discover.Board.placeHeight - 12
                )
                block.cornerRadius = 10
                block.cornerCurve = .continuous
                return block
            }
        }
        places.forEach { layer?.addSublayer($0) }
        paint()
        DiscoverBreath.begin(in: places)
    }

    private func paint() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            veil?.layer?.backgroundColor = MacColors.fill(0.07, light: 0.05).cgColor
            for place in places { place.backgroundColor = MacColors.fill(0.08, light: 0.06).cgColor }
        }
    }
}
