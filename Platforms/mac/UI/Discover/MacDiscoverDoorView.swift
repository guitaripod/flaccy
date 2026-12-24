import AppKit
import FlaccyCore

/// A door to a prize or a decade on the Mac: four of its covers, and for a decade its years written over them.
final class MacDiscoverDoorView: MacDiscoverTile {

    private static let gapUnderCover: CGFloat = 9

    private let mosaic = NSView()
    private let covers = (0..<4).map { _ in MacDiscoverCoverView(radius: 0) }
    private let shade = NSView()
    private let yearsLabel = MacDiscoverText.label(44, .heavy, .white)
    private let titleLabel = MacDiscoverText.label(13, .semibold, lines: 2)
    private let lineLabel = MacDiscoverText.label(12, .regular, .secondaryLabelColor)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        mosaic.wantsLayer = true
        mosaic.layer?.masksToBounds = true
        mosaic.layer?.cornerCurve = .continuous
        shade.wantsLayer = true
        shade.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.42).cgColor
        yearsLabel.alignment = .center
        for view in covers + [shade] { mosaic.addSubview(view) }
        for view in [mosaic, yearsLabel, titleLabel, lineLabel] { addSubview(view) }
        for label in [yearsLabel, titleLabel, lineLabel] { label.setAccessibilityElement(false) }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// How tall a door `side` wide is: a name on two lines and how many albums there are.
    static func height(side: CGFloat) -> CGFloat {
        side + gapUnderCover + 2 * MacDiscoverText.height(.systemFont(ofSize: 13, weight: .semibold)) + 2 + MacDiscoverText.height(.systemFont(ofSize: 12))
    }

    override var isButton: Bool { false }
    override var ring: NSRect { mosaic.frame }

    override func layout() {
        super.layout()
        let side = bounds.width
        mosaic.frame = NSRect(x: 0, y: bounds.height - side, width: side, height: side)
        mosaic.layer?.cornerRadius = ThemeShape.radius(12)
        shade.frame = mosaic.bounds
        for (place, cover) in covers.enumerated() {
            cover.frame = NSRect(x: place % 2 == 0 ? 0 : side / 2, y: place < 2 ? side / 2 : 0, width: side / 2, height: side / 2)
        }
        let years = MacDiscoverText.height(yearsLabel.font)
        yearsLabel.place(x: 6, y: mosaic.frame.midY - years / 2, width: side - 12, height: years)
        let title = MacDiscoverText.height(of: titleLabel, in: side)
        titleLabel.place(x: 0, y: mosaic.frame.minY - Self.gapUnderCover - title, width: side, height: title)
        let line = MacDiscoverText.height(lineLabel.font)
        lineLabel.place(x: 0, y: titleLabel.frame.minY - 2 - line, width: side, height: line)
    }

    func show(_ door: Discover.Door, in world: Discover.World) {
        for (view, album) in zip(covers, door.covers + Array(door.covers.prefix(4 - door.covers.count))) { view.show(world.album(album), side: bounds.width / 2) }
        let title = DiscoverCopy.title(of: door.leads, in: world)
        if case .decade(let decade) = door.leads {
            yearsLabel.stringValue = decade.asYear()
            yearsLabel.font = .systemFont(ofSize: (bounds.width * 0.25).rounded(), weight: .heavy)
            shade.isHidden = false
        } else {
            yearsLabel.stringValue = ""
            shade.isHidden = true
        }
        titleLabel.stringValue = title
        lineLabel.stringValue = DiscoverCopy.line(of: door)
        lineLabel.textColor = door.owned > 0 ? .flaccyAccent : .secondaryLabelColor
        needsLayout = true
        setAccessibilityLabel("\(title), \(DiscoverCopy.line(of: door))")
    }

    override func stateDidChange() {
        mosaic.alphaValue = isPressed ? 0.75 : isHovered ? 0.9 : 1
    }

    override func reset() {
        super.reset()
        covers.forEach { $0.reset() }
    }
}
