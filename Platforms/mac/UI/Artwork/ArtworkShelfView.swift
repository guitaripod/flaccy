import AppKit
import MidgarCore

/// One picture on a shelf: a rounded thumbnail with a line on what it is and a paler one beneath, a ring when it is the one
/// in use and a lift under the pointer. Without a picture it is a blank place that breathes until one arrives.
final class ArtworkShelfTile: NSView {

    struct Model: Equatable {
        let id: String
        let image: CGImage?
        let caption: String
        let detail: String
        let accessibilityLabel: String

        /// Holds the place of a picture that is on its way.
        static func placeholder(_ index: Int) -> Model {
            Model(id: "placeholder-\(index)", image: nil, caption: "", detail: "", accessibilityLabel: "")
        }

        var isPlaceholder: Bool { accessibilityLabel.isEmpty }
    }

    private static let captionGap: CGFloat = 6
    private static let captionHeight: CGFloat = 15
    private static let detailHeight: CGFloat = 14
    private static let cornerRadius: CGFloat = 12
    private static let breath = "breath"

    var onSelect: ((String) -> Void)?

    private(set) var model: Model

    private let imageHost = NSView()
    private let imageLayer = CALayer()
    private let ring = CALayer()
    private let check = NSImageView()
    private static let checkSide: CGFloat = 24
    private let captionLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")

    static func height(forWidth width: CGFloat) -> CGFloat {
        width + captionGap + captionHeight + detailHeight
    }

    init(model: Model) {
        self.model = model
        super.init(frame: .zero)
        focusRingType = .exterior

        imageHost.wantsLayer = true
        imageHost.shapeAsCover(radius: Self.cornerRadius)
        imageHost.layer?.cornerCurve = .continuous
        imageHost.layer?.masksToBounds = true
        imageHost.layer?.backgroundColor = MacColors.onArtwork(0.1).cgColor
        imageLayer.contentsGravity = .resizeAspectFill
        imageHost.layer?.addSublayer(imageLayer)
        ring.borderWidth = 3
        ring.themedCornerRadius = Self.cornerRadius
        ring.cornerCurve = .continuous
        ring.opacity = 0
        imageHost.layer?.addSublayer(ring)

        captionLabel.font = .systemFont(ofSize: 11, weight: .medium)
        captionLabel.textColor = MacColors.onArtwork(0.9)
        detailLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        detailLabel.textColor = MacColors.onArtwork(0.6)
        for label in [captionLabel, detailLabel] {
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
        }
        check.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
        check.setAccessibilityElement(false)
        check.alphaValue = 0
        [imageHost, captionLabel, detailLabel, check].forEach(addSubview)
        wearAccent()
        show(model)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ model: Model) {
        self.model = model
        captionLabel.stringValue = model.caption
        detailLabel.stringValue = model.detail
        toolTip = model.isPlaceholder ? nil : model.accessibilityLabel
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = model.image
        CATransaction.commit()
        if model.isPlaceholder {
            setAccessibilityElement(false)
            breathe()
        } else {
            imageHost.layer?.removeAnimation(forKey: Self.breath)
            speak(as: .button, model.accessibilityLabel)
        }
        window?.invalidateCursorRects(for: self)
    }

    func setSelected(_ selected: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.18)
        ring.opacity = selected ? 1 : 0
        check.alphaValue = selected ? 1 : 0
        CATransaction.commit()
        setAccessibilityValue(selected ? String(localized: "Selected") : nil)
    }

    /// A ring and a checkmark in the accent read on a white cover and on a black one.
    private func wearAccent() {
        let accent = NSColor.flaccyAccent
        effectiveAppearance.performAsCurrentDrawingAppearance { ring.borderColor = accent.cgColor }
        check.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.flaccyOnAccent, accent]))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        wearAccent()
    }

    private func breathe() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let breath = CABasicAnimation(keyPath: "opacity")
        breath.preferredFrameRateRange = MidgarFrameRate.ambient.range()
        breath.fromValue = 1
        breath.toValue = 0.45
        breath.duration = 0.8
        breath.autoreverses = true
        breath.repeatCount = .infinity
        imageHost.layer?.add(breath, forKey: Self.breath)
    }

    private func pick() {
        onSelect?(model.id)
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let width = bounds.width
        imageHost.frame = CGRect(x: 0, y: 0, width: width, height: width)
        check.frame = CGRect(
            x: userInterfaceLayoutDirection == .rightToLeft ? 6 : width - Self.checkSide - 6, y: width - Self.checkSide - 6,
            width: Self.checkSide, height: Self.checkSide
        )
        captionLabel.frame = CGRect(x: -2, y: width + Self.captionGap, width: width + 4, height: Self.captionHeight)
        detailLabel.frame = CGRect(x: -2, y: captionLabel.frame.maxY, width: width + 4, height: Self.detailHeight)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = imageHost.bounds
        ring.frame = imageHost.bounds
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        model.isPlaceholder ? nil : super.hitTest(point)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        guard !model.isPlaceholder else { return }
        imageHost.animator().alphaValue = 0.85
    }

    override func mouseExited(with event: NSEvent) {
        imageHost.animator().alphaValue = 1
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { pick() }
    }

    /// Only where the keyboard reaches every control: a click must leave the arrow keys with the framed picture.
    override var acceptsFirstResponder: Bool { NSApp.isFullKeyboardAccessEnabled && !model.isPlaceholder }

    override func becomeFirstResponder() -> Bool {
        scrollToVisible(bounds)
        return super.becomeFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers {
        case " ", "\r": pick()
        default: super.keyDown(with: event)
        }
    }

    override var focusRingMaskBounds: NSRect { imageHost.frame }

    override func drawFocusRingMask() {
        let radius = imageHost.layer?.cornerRadius ?? Self.cornerRadius
        NSBezierPath(roundedRect: imageHost.frame, xRadius: radius, yRadius: radius).fill()
    }

    override func accessibilityPerformPress() -> Bool {
        press { [weak self] in self?.pick() }
    }

    override func resetCursorRects() {
        if !model.isPlaceholder { addCursorRect(bounds, cursor: .pointingHand) }
    }
}

/// Lays tiles out in one row that is as long as they are, or in as many columns as fit its width, each column as wide as an
/// even share of it.
private final class ArtworkTileBoard: NSView {

    enum Arrangement {
        case row
        case grid
    }

    private static let tileSide: CGFloat = 96
    private static let gap: CGFloat = 12
    private static let lineGap: CGFloat = 14

    private let arrangement: Arrangement

    var tiles = [ArtworkShelfTile]() {
        didSet {
            let kept = Set(tiles.map(ObjectIdentifier.init))
            for tile in oldValue where !kept.contains(ObjectIdentifier(tile)) { tile.removeFromSuperview() }
            for tile in tiles where tile.superview !== self { addSubview(tile) }
            invalidateIntrinsicContentSize()
            needsLayout = true
        }
    }

    init(_ arrangement: Arrangement) {
        self.arrangement = arrangement
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var columns: Int {
        switch arrangement {
        case .row: max(tiles.count, 1)
        case .grid: max(Int((bounds.width + Self.gap) / (Self.tileSide + Self.gap)), 1)
        }
    }

    private var tileWidth: CGFloat {
        switch arrangement {
        case .row: Self.tileSide
        case .grid: max((bounds.width - CGFloat(columns - 1) * Self.gap) / CGFloat(columns), 1)
        }
    }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        guard !tiles.isEmpty else { return NSSize(width: NSView.noIntrinsicMetric, height: 0) }
        let lines = CGFloat((tiles.count + columns - 1) / columns)
        let height = lines * ArtworkShelfTile.height(forWidth: tileWidth) + (lines - 1) * Self.lineGap
        switch arrangement {
        case .row: return NSSize(width: CGFloat(tiles.count) * (Self.tileSide + Self.gap) - Self.gap, height: height)
        case .grid: return NSSize(width: NSView.noIntrinsicMetric, height: height)
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let isNewWidth = newSize.width != frame.width
        super.setFrameSize(newSize)
        guard isNewWidth, arrangement == .grid else { return }
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let (columns, width) = (columns, tileWidth)
        let height = ArtworkShelfTile.height(forWidth: width)
        let isMirrored = userInterfaceLayoutDirection == .rightToLeft
        for (index, tile) in tiles.enumerated() {
            let leading = CGFloat(index % columns) * (width + Self.gap)
            tile.frame = CGRect(
                x: isMirrored ? bounds.width - leading - width : leading,
                y: CGFloat(index / columns) * (height + Self.lineGap), width: width, height: height
            )
        }
    }
}

/// A titled shelf of pictures: a row that scrolls sideways, or, where there are many to choose from, a grid that grows
/// downwards in the page it lies on. It has a spinner beside its title and a line of words for when it is empty, with Try
/// Again where trying again may help.
final class ArtworkShelfView: NSView {

    var onSelect: ((String) -> Void)?
    var onRetry: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let retryButton = NSButton(title: String(localized: "Try Again"), target: nil, action: nil)
    private let board: ArtworkTileBoard
    private let shelf: NSView
    private var tiles: [String: ArtworkShelfTile] = [:]
    private var selectedID: String?

    /// A row for a handful of pictures. With `controls`, which lie between the title and the pictures, a grid.
    init(title: String, controls: NSView? = nil) {
        board = ArtworkTileBoard(controls == nil ? .row : .grid)
        shelf = controls == nil ? Self.sidewaysScroller(of: board) : board
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = MacColors.onArtwork()
        titleLabel.setAccessibilityRole(.staticText)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        let header = NSStackView(views: [titleLabel, spinner])
        header.orientation = .horizontal
        header.spacing = 8
        header.alignment = .centerY

        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = MacColors.onArtwork(0.6)
        retryButton.bezelStyle = .rounded
        retryButton.target = self
        retryButton.action = #selector(retry)

        let parts = [header] + (controls.map { [$0] } ?? []) + [shelf, statusLabel, retryButton]
        let column = NSStackView(views: parts)
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 10
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
        ] + parts.dropLast().map { $0.widthAnchor.constraint(equalTo: column.widthAnchor) })
        showStatus(nil)
        setTiles([])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func sidewaysScroller(of board: ArtworkTileBoard) -> NSView {
        let scrollView = NSScrollView()
        scrollView.documentView = board
        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.horizontalScrollElasticity = .allowed
        scrollView.verticalScrollElasticity = .none
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            board.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            board.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            scrollView.heightAnchor.constraint(equalTo: board.heightAnchor, constant: 10),
        ])
        return scrollView
    }

    /// How many pictures there are to pick from.
    var tileCount: Int { tiles.values.count { !$0.model.isPlaceholder } }

    func setBusy(_ busy: Bool) {
        if busy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }

    func showStatus(_ text: String?, offersRetry: Bool = false) {
        statusLabel.stringValue = text ?? ""
        statusLabel.isHidden = text == nil
        retryButton.isHidden = !offersRetry
    }

    /// Shows `models` in their order. A tile that is there already stays the same view, so nothing blinks while covers are
    /// still arriving.
    func setTiles(_ models: [ArtworkShelfTile.Model]) {
        var shown: [String: ArtworkShelfTile] = [:]
        for model in models {
            let tile = tiles[model.id] ?? makeTile(model)
            if tile.model != model { tile.show(model) }
            tile.setSelected(model.id == selectedID)
            shown[model.id] = tile
        }
        tiles = shown
        board.tiles = models.compactMap { shown[$0.id] }
        shelf.isHidden = models.isEmpty
    }

    private func makeTile(_ model: ArtworkShelfTile.Model) -> ArtworkShelfTile {
        let tile = ArtworkShelfTile(model: model)
        if !model.isPlaceholder { tile.onSelect = { [weak self] id in self?.onSelect?(id) } }
        return tile
    }

    func select(_ id: String?) {
        selectedID = id
        for (tileID, tile) in tiles { tile.setSelected(tileID == id) }
    }

    @objc private func retry() {
        onRetry?()
    }
}
