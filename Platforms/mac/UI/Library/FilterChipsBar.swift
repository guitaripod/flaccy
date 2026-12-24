import AppKit
import Combine

/// One selectable capsule: a stable id, the words on it and its glyph, or no
/// glyph when `icon` is empty. A chip that carries `hasMenu` shows a chevron
/// and offers a menu of its own.
struct FilterChip: Equatable {
    let id: String
    var title: String
    let icon: String
    var hasMenu = false

    init(id: String, title: String, icon: String, hasMenu: Bool = false) {
        self.id = id
        self.title = title
        self.icon = icon
        self.hasMenu = hasMenu
    }

    init(filter: LibraryFilter) {
        self.init(id: filter.rawValue, title: filter.displayName, icon: filter.icon)
    }
}

/// Horizontal row of quick-pivot filter chips mirroring the iOS
/// FilterChipsView: one selected capsule, hover brightening, adaptive colors
/// that hold up in both appearances. A row with more chips than room scrolls,
/// and fades out at the edge the others lie behind.
final class FilterChipsBar: NSView {

    private static let fadeWidth: CGFloat = 28

    var onSelect: ((LibraryFilter) -> Void)?
    var onSelectChip: ((String) -> Void)?
    var menuProvider: ((String) -> NSMenu?)?

    /// The chip a lit chip falls back to when it is clicked again, marked with
    /// a cross while it can, so the way back to everything is always the chip
    /// in view. Nil leaves a lit chip lit.
    var clearChipID: String?

    private let scrollView = NSScrollView()
    private let stack = NSStackView()
    private let fade = CAGradientLayer()
    private var buttons: [ChipButton] = []
    private var follows: [AnyCancellable] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        wantsLayer = true
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        layer?.mask = fade

        stack.orientation = .horizontal
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        let clipDocument = FlippedView()
        clipDocument.translatesAutoresizingMaskIntoConstraints = false
        clipDocument.addSubview(stack)

        scrollView.documentView = clipDocument
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.verticalScrollElasticity = .none
        scrollView.drawsBackground = false
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            stack.topAnchor.constraint(equalTo: clipDocument.topAnchor),
            stack.leadingAnchor.constraint(equalTo: clipDocument.leadingAnchor),
            stack.bottomAnchor.constraint(equalTo: clipDocument.bottomAnchor),
            clipDocument.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
            clipDocument.heightAnchor.constraint(equalTo: scrollView.heightAnchor),
        ])
        follow(clipDocument)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        fadeEdges()
    }

    /// Keeps the fade in step with the row as it scrolls and as its chips change their words.
    private func follow(_ document: NSView) {
        let clip = scrollView.contentView
        clip.postsBoundsChangedNotifications = true
        document.postsFrameChangedNotifications = true
        follows = [(NSView.boundsDidChangeNotification, clip), (NSView.frameDidChangeNotification, document)].map { name, view in
            NotificationCenter.default.publisher(for: name, object: view).sink { [weak self] _ in self?.fadeEdges() }
        }
    }

    /// Fades the row out over the last stretch of an edge that hides chips, less and less as its end comes into view.
    private func fadeEdges() {
        guard bounds.width > 0, let document = scrollView.documentView else { return }
        let seen = scrollView.contentView.bounds
        let left = min(max(seen.minX - document.frame.minX, 0), Self.fadeWidth)
        let right = min(max(document.frame.maxX - seen.maxX, 0), Self.fadeWidth)
        let ink = { (hidden: CGFloat) in NSColor.black.withAlphaComponent(1 - hidden / Self.fadeWidth).cgColor }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        fade.colors = [ink(left), ink(0), ink(0), ink(right)]
        fade.locations = [0, left / bounds.width, 1 - right / bounds.width, 1].map { NSNumber(value: Double($0)) }
        CATransaction.commit()
    }

    func configure(filters: [LibraryFilter], selected: LibraryFilter) {
        configure(chips: filters.map(FilterChip.init(filter:)), selected: selected.rawValue)
    }

    func configure(chips: [FilterChip], selected: String) {
        buttons.forEach { $0.removeFromSuperview() }
        buttons = chips.map { chip in
            let button = ChipButton(chip: chip)
            button.onClick = { [weak self] in self?.choose(chip.id) }
            button.menuProvider = { [weak self] in self?.menuProvider?(chip.id) }
            return button
        }
        buttons.forEach { stack.addArrangedSubview($0) }
        light(selected)
        DispatchQueue.main.async { [weak self] in self?.reveal(selected) }
    }

    /// Rewords chips in place, so a chip whose title carries a setting
    /// ("Most Played · 7D") can change without the bar being rebuilt.
    func update(chips: [FilterChip]) {
        for chip in chips {
            buttons.first { $0.chip.id == chip.id }?.apply(chip)
        }
    }

    func setSelected(_ filter: LibraryFilter) {
        setSelected(id: filter.rawValue)
    }

    /// Lights the chip, and scrolls it into view when the selection moved; the
    /// same selection repeated by a refresh leaves the row where it was.
    func setSelected(id: String) {
        let moved = chosenID != id
        light(id)
        if moved { reveal(id) }
    }

    private var chosenID: String? {
        buttons.first(where: \.isChosen)?.chip.id
    }

    private func light(_ id: String) {
        let canClear = clearChipID.map { clear in buttons.contains { $0.chip.id == clear } } ?? false
        for button in buttons {
            button.isChosen = button.chip.id == id
            button.clears = canClear && button.isChosen && button.chip.id != clearChipID
        }
    }

    private func reveal(_ id: String) {
        guard let button = buttons.first(where: { $0.chip.id == id }) else { return }
        button.scrollToVisible(button.bounds.insetBy(dx: -Self.fadeWidth, dy: 0))
    }

    private func choose(_ id: String) {
        let target = buttons.first(where: { $0.chip.id == id })?.clears == true ? (clearChipID ?? id) : id
        setSelected(id: target)
        onSelectChip?(target)
        if let filter = LibraryFilter(rawValue: target) {
            onSelect?(filter)
        }
    }
}

private final class ChipButton: NSControl {

    private(set) var chip: FilterChip
    var onClick: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?

    var isChosen = false {
        didSet {
            applyColors()
            setAccessibilityValue(isChosen ? 1 : 0)
        }
    }

    /// True while clicking the chip goes back to All; a chip without a menu of
    /// its own shows a cross where the menu's chevron would be.
    var clears = false {
        didSet { applyTrailingMark() }
    }

    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let chevron = NSImageView()
    private var isHovered = false

    private static let chevronHitWidth: CGFloat = 26

    init(chip: FilterChip) {
        self.chip = chip
        super.init(frame: .zero)
        wantsLayer = true
        layer?.themedCornerRadius = 13
        layer?.cornerCurve = .continuous

        iconView.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        label.font = .systemFont(ofSize: 11.5, weight: .semibold)
        chevron.symbolConfiguration = .init(pointSize: 8, weight: .bold)

        let stack = NSStackView(views: [iconView, label, chevron])
        stack.orientation = .horizontal
        stack.spacing = 5
        stack.edgeInsets = NSEdgeInsets(top: 5, left: 11, bottom: 5, right: 11)
        stack.keepInsetsAcross()
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        speak(as: .radioButton, chip.title)
        apply(chip)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(_ chip: FilterChip) {
        self.chip = chip
        iconView.image = NSImage(systemSymbolName: chip.icon, accessibilityDescription: nil)
        iconView.isHidden = chip.icon.isEmpty
        label.stringValue = chip.title
        setAccessibilityLabel(String(localized: "Filter: \(chip.title)"))
        applyTrailingMark()
        applyColors()
    }

    private func applyTrailingMark() {
        let symbol = chip.hasMenu ? "chevron.down" : "xmark"
        chevron.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        chevron.isHidden = !chip.hasMenu && !clears
        setAccessibilityHelp(clears ? String(localized: "Shows everything again") : nil)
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
        applyColors()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyColors()
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return }
        if chip.hasMenu, isOnChevron(point), let menu = menuProvider?() {
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: self)
        } else {
            onClick?()
        }
    }

    /// Whether a click fell on the chevron at the chip's far end, which is its left end where one reads from the right.
    private func isOnChevron(_ point: NSPoint) -> Bool {
        let fromTheEnd = userInterfaceLayoutDirection == .rightToLeft ? point.x : bounds.width - point.x
        return fromTheEnd < Self.chevronHitWidth
    }

    override func accessibilityPerformPress() -> Bool {
        press { [weak self] in self?.onClick?() }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        chip.hasMenu ? menuProvider?() : nil
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance { [self] in
            if isChosen {
                layer?.backgroundColor = NSColor.flaccyLabel.cgColor
                label.textColor = .flaccyWindowBackground
                iconView.contentTintColor = .flaccyWindowBackground
                chevron.contentTintColor = .flaccyWindowBackground
            } else {
                let base = NSColor.labelColor.withAlphaComponent(isHovered ? 0.16 : 0.09)
                layer?.backgroundColor = base.cgColor
                label.textColor = .labelColor
                iconView.contentTintColor = .flaccySecondaryLabel
                chevron.contentTintColor = .flaccySecondaryLabel
            }
        }
    }
}
