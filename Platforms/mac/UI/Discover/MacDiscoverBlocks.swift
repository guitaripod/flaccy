import AppKit
import FlaccyCore

/// The top of Discover's page on the Mac: today's album alone, or in a big window a stage with a ranking beside it, the
/// calendar of what is coming and, on the biggest displays, more lists.
final class MacDiscoverStageView: NSView {

    let today = MacDiscoverTodayView()
    private var lists: [MacDiscoverListView] = []
    private var front: Discover.Front?

    weak var delegate: MacDiscoverShelfDelegate? {
        didSet { for list in lists { list.delegate = delegate } }
    }

    init() {
        super.init(frame: .zero)
        addSubview(today)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    /// Shows what stands beside today's album. The card itself is shown by whoever knows its words.
    func show(_ beside: [Discover.Shelf], on front: Discover.Front, in world: Discover.World, _ person: Discover.Person, _ day: Discover.Day) {
        fit(front)
        while lists.count < beside.count { addList() }
        for (place, list) in lists.enumerated() {
            list.isHidden = place >= beside.count
            if place < beside.count { list.show(beside[place], most: front.places, in: world, person, day) }
        }
    }

    /// Gives what stands here already the room it has on this page.
    func fit(_ front: Discover.Front) {
        self.front = front
        today.isLarge = front.hasStage
        needsLayout = true
    }

    private func addList() {
        let list = MacDiscoverListView()
        list.delegate = delegate
        addSubview(list)
        lists.append(list)
    }

    func followPreview() {
        for list in lists { list.followPreview() }
    }

    /// Puts the lists beside the card, which takes the room of those there are none for as well.
    override func layout() {
        super.layout()
        guard let front else { return }
        let isReversed = userInterfaceLayoutDirection == .rightToLeft
        let shown = lists.filter { !$0.isHidden }
        let card = bounds.width - CGFloat(shown.count) * (front.list + front.gap)
        func place(_ view: NSView, _ x: CGFloat, _ width: CGFloat) {
            view.frame = NSRect(x: isReversed ? bounds.width - x - width : x, y: 0, width: width, height: bounds.height)
        }
        place(today, 0, card)
        for (turn, list) in shown.enumerated() { place(list, card + front.gap + CGFloat(turn) * (front.list + front.gap), front.list) }
    }
}

/// Where today's album will stand, while the catalogue it is picked from is still on its way.
final class MacDiscoverWaitingView: NSView {

    private let label = MacDiscoverText.label(14, .medium, .secondaryLabelColor, lines: 3)
    private let spinner = NSProgressIndicator()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        label.alignment = .center
        label.stringValue = String(localized: "Getting the catalog. Today's Album is picked from it.")
        spinner.style = .spinning
        spinner.controlSize = .small
        addSubview(spinner)
        addSubview(label)
        restyle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { spinner.stopAnimation(nil) } else { spinner.startAnimation(nil) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        restyle()
    }

    private func restyle() {
        layer?.cornerRadius = ThemeShape.radius(22)
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = MacColors.fill(0.07, light: 0.05).cgColor }
    }

    override func layout() {
        super.layout()
        let width = min(bounds.width - 48, 420)
        let height = MacDiscoverText.height(of: label, in: width)
        let top = (bounds.height - height - 28) / 2
        spinner.frame = NSRect(x: bounds.midX - 8, y: top, width: 16, height: 16)
        label.place(x: (bounds.width - width) / 2, y: top + 28, width: width, height: height)
    }
}

/// Why the page is an old one, with a way to ask again.
final class MacDiscoverNoticeView: NSView {

    static let height: CGFloat = 24
    private let icon = NSImageView()
    private let label = MacDiscoverText.label(12.5, .regular, .secondaryLabelColor)
    private let button = MacHomeLinkButton(title: String(localized: "Try Again"))
    var onRetry: (() -> Void)? {
        get { button.onClick }
        set { button.onClick = newValue }
    }

    init() {
        super.init(frame: .zero)
        icon.image = MacSymbolImage.configured("wifi.exclamationmark", pointSize: 12.5, weight: .medium)
        icon.contentTintColor = .secondaryLabelColor
        icon.imageScaling = .scaleNone
        for view in [icon, label, button] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    func show(_ notice: String) {
        label.stringValue = notice
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let isReversed = userInterfaceLayoutDirection == .rightToLeft
        let link = button.fittingSize
        let words = min(MacDiscoverText.width(of: label), bounds.width - 26 - 14 - link.width)
        let tall = MacDiscoverText.height(label.font)
        func x(_ start: CGFloat, _ width: CGFloat) -> CGFloat { isReversed ? bounds.width - start - width : start }
        icon.frame = NSRect(x: x(0, 18), y: (bounds.height - 18) / 2, width: 18, height: 18)
        label.place(x: x(26, words), y: (bounds.height - tall) / 2, width: words, height: tall)
        button.frame = NSRect(x: x(26 + words + 14, link.width), y: (bounds.height - link.height) / 2, width: link.width, height: link.height)
    }
}

/// A card that says one thing about the page and offers one step: the plan once the free days are over, or music while
/// there is too little to go by.
final class MacDiscoverPromptView: NSView {

    private static let side: CGFloat = 92
    private static let pad: CGFloat = 22
    private static let widestWords: CGFloat = 640
    /// How far each cover stands from the one before it.
    private static let step: CGFloat = 58
    /// From here on a card has room for more covers than the fewest.
    private static let wide: CGFloat = 1_080
    private static let fewest = 3

    private let titleLabel = MacDiscoverText.label(19, .bold, lines: 2)
    private let detailLabel = MacDiscoverText.label(13.5, .regular, .secondaryLabelColor, lines: 5)
    private var button: MacHomeFilledButton?
    private let covers = (0..<5).map { _ in MacDiscoverCoverView(radius: 8, hasShadow: true) }
    private var albums = 0
    private var said = ""
    var onPress: ((MacHomeInteractiveView) -> Void)?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        for cover in covers.reversed() {
            cover.cast(0)
            addSubview(cover)
        }
        for label in [titleLabel, detailLabel] { addSubview(label) }
        restyle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        restyle()
    }

    private func restyle() {
        layer?.cornerRadius = ThemeShape.radius(22)
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = MacColors.fill(0.07, light: 0.05).cgColor }
    }

    func show(_ prompt: DiscoverPageModel.Prompt) {
        titleLabel.stringValue = prompt.title
        detailLabel.stringValue = prompt.detail
        if said != prompt.button {
            said = prompt.button
            button?.removeFromSuperview()
            let fresh = MacHomeFilledButton(title: prompt.button, symbol: prompt.symbol)
            fresh.onClick = { [weak self, weak fresh] in fresh.map { self?.onPress?($0) } }
            addSubview(fresh)
            button = fresh
        }
        albums = prompt.covers.count
        for (cover, album) in zip(covers, prompt.covers) { cover.show(album, side: Self.side) }
        needsLayout = true
    }

    /// How many covers stand beside the words in a card this wide.
    private func hand(in width: CGFloat) -> Int {
        albums < Self.fewest ? 0 : min(albums, width < Self.wide ? Self.fewest : covers.count)
    }

    private func words(in width: CGFloat) -> CGFloat {
        let hand = hand(in: width)
        let fan = hand == 0 ? 0 : Self.side + CGFloat(hand - 1) * Self.step + 28
        return min(width - 2 * Self.pad - fan, Self.widestWords)
    }

    func height(in width: CGFloat) -> CGFloat {
        let words = words(in: width)
        let text = MacDiscoverText.height(of: titleLabel, in: words) + 5 + MacDiscoverText.height(of: detailLabel, in: words) + 16 + 32
        return 2 * Self.pad + max(text, hand(in: width) == 0 ? 0 : Self.side + 10)
    }

    override func layout() {
        super.layout()
        let isReversed = userInterfaceLayoutDirection == .rightToLeft
        let words = words(in: bounds.width)
        let x = isReversed ? bounds.width - Self.pad - words : Self.pad
        var y = Self.pad
        for (label, gap) in [(titleLabel, 5), (detailLabel, 16)] as [(NSTextField, CGFloat)] {
            let height = MacDiscoverText.height(of: label, in: words)
            label.place(x: x, y: y, width: words, height: height)
            y += height + gap
        }
        if let button {
            let size = button.fittingSize
            button.frame = NSRect(x: isReversed ? bounds.width - Self.pad - size.width : Self.pad, y: y, width: size.width, height: size.height)
        }
        let hand = hand(in: bounds.width)
        for (place, cover) in covers.enumerated() {
            cover.isHidden = place >= hand
            let start = Self.pad + CGFloat(hand - 1 - place) * Self.step
            let y = (bounds.height - Self.side) / 2 + (place.isMultiple(of: 2) ? 3 : -3)
            cover.frame = NSRect(x: isReversed ? start : bounds.width - start - Self.side, y: y, width: Self.side, height: Self.side)
        }
    }
}

/// Where everything on a page comes from and under which licence, with the way there.
final class MacDiscoverSourcesView: NSTextView {

    static func make() -> MacDiscoverSourcesView {
        let view = MacDiscoverSourcesView(frame: .zero)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        return view
    }

    func show(_ sources: DiscoverSources, colour: NSColor, link: NSColor) {
        let text = NSMutableAttributedString(string: sources.sentence, attributes: [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: colour])
        for place in sources.places { text.addAttribute(.link, value: place.url, range: place.range) }
        textStorage?.setAttributedString(text)
        linkTextAttributes = [.foregroundColor: link, .cursor: NSCursor.pointingHand]
    }

    func height(in width: CGFloat) -> CGFloat {
        guard let textStorage, width > 0 else { return 0 }
        return textStorage.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height.rounded(.up) + 2
    }
}
