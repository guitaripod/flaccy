import AppKit
import FlaccyCore

/// Today's album on the Mac: what it is, why it was picked for this person, what the critics gave it and how its story
/// begins, over its own cover in a blur. It lies beside its cover, and stands under it on a stage nearly as tall as it is
/// wide; what room is left over goes to the critics.
final class MacDiscoverTodayView: MacDiscoverTile {

    /// How tall the card is where it has the page's width to itself.
    static let lyingHeight: CGFloat = 300
    private static let pad: CGFloat = 22
    private static let radius: CGFloat = 22
    private static let gapOverButtons: CGFloat = 16

    private let washLayer = CALayer()
    private let shade = CAGradientLayer()
    private let cover = MacDiscoverCoverView(radius: 12, hasShadow: true)
    private let eyebrow = MacDiscoverText.label(11, .bold, .white.withAlphaComponent(0.72))
    private let titleLabel = MacDiscoverText.label(26, .bold, .white, lines: 2)
    private let artistLabel = MacDiscoverText.label(16, .medium, .white.withAlphaComponent(0.86))
    private let reasonIcon = NSImageView()
    private let reasonLabel = MacDiscoverText.label(13, .semibold, .white)
    private let score = MacDiscoverScoreView()
    private let factsLabel = MacDiscoverText.label(13, .medium, .white.withAlphaComponent(0.72), lines: 3)
    private let storyLabel = MacDiscoverText.label(13.5, .regular, .white.withAlphaComponent(0.8), lines: 2)
    private let verdicts = MacDiscoverVerdictsView()
    private let actions = MacDiscoverActionRow()
    private var words: DiscoverTodayWords?
    private var album: Discover.Album?
    private var blurring: Task<Void, Never>?

    /// Whether the card is on a stage, where its words are larger.
    var isLarge = false {
        didSet {
            guard isLarge != oldValue else { return }
            dressLabels()
            needsLayout = true
        }
    }

    /// Called with the cover once it is there, for the page to take its colour from.
    var onPicture: ((CGImage) -> Void)? {
        didSet { cover.picture.map { onPicture?($0) } }
    }
    var onMain: (() -> Void)? {
        get { actions.onMain }
        set { actions.onMain = newValue }
    }
    var onGet: ((NSView) -> Void)? {
        get { actions.onGet }
        set { actions.onGet = newValue }
    }
    var onPreview: (() -> Void)? {
        get { actions.onPreview }
        set { actions.onPreview = newValue }
    }

    init() {
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
        washLayer.contentsGravity = .resizeAspectFill
        shade.colors = [NSColor.black.withAlphaComponent(0.3).cgColor, NSColor.black.withAlphaComponent(0.6).cgColor]
        for part in [washLayer, shade] { layer?.addSublayer(part) }
        eyebrow.attributedStringValue = NSAttributedString(string: DiscoverCopy.todaysAlbum.localizedUppercase, attributes: [
            .kern: 0.8, .font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: NSColor.white.withAlphaComponent(0.72),
        ])
        reasonIcon.contentTintColor = .white
        reasonIcon.imageScaling = .scaleNone
        for view in [cover, eyebrow, titleLabel, artistLabel, reasonIcon, reasonLabel, score, factsLabel, storyLabel, verdicts, actions] { addSubview(view) }
        for label in [eyebrow, titleLabel, artistLabel, reasonIcon, reasonLabel, factsLabel, storyLabel] { label.setAccessibilityElement(false) }
        cover.cast(0.4)
        cover.onPicture = { [weak self] picture in
            self?.blur(picture)
            self?.onPicture?(picture)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        dressLabels()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    isolated deinit { blurring?.cancel() }

    override var isFlipped: Bool { true }
    override var ringRadius: CGFloat { Self.radius }

    /// The card answers for itself as one button, and the buttons on it stand beside it.
    override func accessibilityChildren() -> [Any]? { [actions] }

    private func dressLabels() {
        titleLabel.font = .systemFont(ofSize: isLarge ? 34 : 26, weight: .bold)
        titleLabel.maximumNumberOfLines = isLarge ? 3 : 2
        artistLabel.font = .systemFont(ofSize: isLarge ? 19 : 16, weight: .medium)
        reasonLabel.font = .systemFont(ofSize: isLarge ? 14.5 : 13, weight: .semibold)
        factsLabel.font = .systemFont(ofSize: isLarge ? 14 : 13, weight: .medium)
        storyLabel.font = .systemFont(ofSize: isLarge ? 15 : 13.5)
    }

    private var isReversed: Bool { userInterfaceLayoutDirection == .rightToLeft }

    /// Whether the words stand beside the cover and not under it.
    private var lies: Bool { !isLarge || bounds.width >= bounds.height * 1.35 }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = ThemeShape.radius(Self.radius)
        washLayer.frame = bounds.insetBy(dx: -40, dy: -40)
        shade.frame = bounds
        CATransaction.commit()
        let room = bounds.insetBy(dx: Self.pad, dy: Self.pad)
        guard words != nil, room.width > 160, room.height > 160 else { return }
        if lies { layLying(in: room) } else { layStanding(in: room) }
    }

    /// Puts a view into the card, mirrored for a page that is read from the right.
    private func put(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
        let x = isReversed ? bounds.width - x - width : x
        if let label = view as? NSTextField {
            label.place(x: x, y: y, width: width, height: height)
        } else {
            view.frame = NSRect(x: x, y: y, width: max(width, 0), height: max(height, 0))
        }
    }

    /// Lays a label from `y` down and answers where the next one starts.
    private func stack(_ label: NSTextField, at x: CGFloat, _ y: CGFloat, _ width: CGFloat, gap: CGFloat) -> CGFloat {
        let height = MacDiscoverText.height(of: label, in: width)
        put(label, x, y, width, height)
        return height > 0 ? y + height + gap : y
    }

    private func layReason(at x: CGFloat, _ y: CGFloat, _ width: CGFloat, gap: CGFloat) -> CGFloat {
        let tall = MacDiscoverText.height(reasonLabel.font)
        put(reasonIcon, x, y, 18, tall)
        put(reasonLabel, x + 24, y, width - 24, tall)
        return y + tall + gap
    }

    private func layLying(in room: NSRect) {
        let side = min(room.height, room.width * (isLarge ? 0.5 : 0.42)).rounded()
        album.map { cover.show($0, side: side) }
        put(cover, room.minX, room.minY + ((room.height - side) / 2).rounded(), side, side)
        let x = room.minX + side + 26
        let width = room.maxX - x
        let foot = room.maxY - MacDiscoverActionRow.height
        put(actions, x, foot, min(actions.width, width), MacDiscoverActionRow.height)
        var y = stack(eyebrow, at: x, room.minY, width, gap: 8)
        y = stack(titleLabel, at: x, y, width, gap: 3)
        y = stack(artistLabel, at: x, y, width, gap: isLarge ? 12 : 9)
        y = layReason(at: x, y, width, gap: isLarge ? 16 : 10)
        y = layGlance(at: x, y, width)
        layRest(at: x, y, width, until: foot - Self.gapOverButtons)
    }

    /// The score and beside it what kind of album it is.
    private func layGlance(at x: CGFloat, _ y: CGFloat, _ width: CGFloat) -> CGFloat {
        let start = score.isHidden ? 0 : score.width + 20
        let facts = MacDiscoverText.height(of: factsLabel, in: width - start)
        let tall = max(score.isHidden ? 0 : MacDiscoverScoreView.height, facts)
        guard tall > 0 else { return y }
        put(score, x, y + ((tall - MacDiscoverScoreView.height) / 2).rounded(), score.width, MacDiscoverScoreView.height)
        put(factsLabel, x + start, y + ((tall - facts) / 2).rounded(), width - start, facts)
        return y + tall + (isLarge ? 16 : 10)
    }

    /// The story in as many whole lines as fit, and under it the critics in what is left.
    private func layRest(at x: CGFloat, _ y: CGFloat, _ width: CGFloat, until foot: CGFloat) {
        let line = MacDiscoverText.height(storyLabel.font)
        let lines = max(Int((foot - y) / line), 0)
        storyLabel.isHidden = lines == 0 || storyLabel.stringValue.isEmpty
        storyLabel.maximumNumberOfLines = max(lines, 1)
        let story = min(MacDiscoverText.height(of: storyLabel, in: width), max(foot - y, 0))
        put(storyLabel, x, y, width, story)
        let top = y + (story > 0 ? story + 14 : 0)
        layVerdicts(at: x, top, width, until: foot)
    }

    private func layVerdicts(at x: CGFloat, _ y: CGFloat, _ width: CGFloat, until foot: CGFloat) {
        let columns = width >= 420 ? 2 : 1
        let lines = max(Int((foot - y) / MacDiscoverVerdictsView.lineHeight), 0)
        let shown = lines >= 2 ? words?.verdicts ?? [] : []
        verdicts.show(Array(shown.prefix(lines * columns)), columns: columns)
        put(verdicts, x, y, width, CGFloat(lines) * MacDiscoverVerdictsView.lineHeight)
    }

    /// The cover and beside it what is known of the album at a glance; the words under both.
    private func layStanding(in room: NSRect) {
        let side = min(room.height * 0.52, room.width * 0.54).rounded()
        let top = stack(eyebrow, at: room.minX, room.minY, room.width, gap: 10)
        album.map { cover.show($0, side: side) }
        put(cover, room.minX, top, side, side)
        layAside(at: room.minX + side + 22, top, room.width - side - 22, side)
        let foot = room.maxY - MacDiscoverActionRow.height
        put(actions, room.minX, foot, min(actions.width, room.width), MacDiscoverActionRow.height)
        var y = stack(titleLabel, at: room.minX, top + side + 16, room.width, gap: 3)
        y = stack(artistLabel, at: room.minX, y, room.width, gap: 10)
        y = layReason(at: room.minX, y, room.width, gap: 12)
        layStory(at: room.minX, y, room.width, until: foot - Self.gapOverButtons)
    }

    private func layStory(at x: CGFloat, _ y: CGFloat, _ width: CGFloat, until foot: CGFloat) {
        let lines = max(Int((foot - y) / MacDiscoverText.height(storyLabel.font)), 0)
        storyLabel.isHidden = lines == 0 || storyLabel.stringValue.isEmpty
        storyLabel.maximumNumberOfLines = max(lines, 1)
        put(storyLabel, x, y, width, min(MacDiscoverText.height(of: storyLabel, in: width), max(foot - y, 0)))
    }

    /// The score, the critics and the kind of album, as tall as the cover they stand beside.
    private func layAside(at x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
        let facts = MacDiscoverText.height(of: factsLabel, in: width)
        put(score, x, y, score.width, MacDiscoverScoreView.height)
        put(factsLabel, x, y + height - facts, width, facts)
        let top = y + (score.isHidden ? 0 : MacDiscoverScoreView.height + 12)
        let lines = max(Int((y + height - facts - 10 - top) / MacDiscoverVerdictsView.lineHeight), 0)
        verdicts.show(Array((words?.verdicts ?? []).prefix(lines)), columns: 1)
        put(verdicts, x, top, width, CGFloat(lines) * MacDiscoverVerdictsView.lineHeight)
    }

    func show(_ words: DiscoverTodayWords, of album: Discover.Album) {
        self.album = album
        layer?.backgroundColor = (album.colour == 0 ? NSColor.darkGray : NSColor(cover: album.colour)).cgColor
        actions.show(words.place, canPreview: words.canPreview, isPreviewing: words.isPreviewing)
        guard words != self.words else { return }
        self.words = words
        titleLabel.stringValue = words.title
        artistLabel.stringValue = words.artist
        reasonLabel.stringValue = words.reason
        reasonIcon.image = MacSymbolImage.configured(words.isTheirs ? "headphones" : "chart.line.uptrend.xyaxis", pointSize: 13, weight: .semibold)
        factsLabel.stringValue = [words.facts, words.length].filter { !$0.isEmpty }.joined(separator: "\n")
        storyLabel.stringValue = words.story
        score.show(words.score, reviews: words.reviews)
        setAccessibilityLabel(words.spoken)
        needsLayout = true
    }

    override func stateDidChange() {
        cover.cast(isHovered ? 1 : 0.4)
        shade.opacity = isHovered ? 0.86 : 1
        alphaValue = isPressed ? 0.9 : 1
    }

    /// Lays the cover, blurred, behind the words. It is made once for a cover, away from the main thread.
    private func blur(_ picture: CGImage) {
        blurring?.cancel()
        blurring = Task { [weak self] in
            let wash = await Self.wash(picture)
            guard !Task.isCancelled, let self else { return }
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.35
            washLayer.add(fade, forKey: "wash")
            washLayer.contents = wash
        }
    }

    @concurrent
    nonisolated private static func wash(_ picture: CGImage) async -> CGImage? {
        MacCoverWash.of(picture)
    }
}

/// What the publications gave an album, one to a line, in one column or in two.
final class MacDiscoverVerdictsView: NSView {

    static let lineHeight: CGFloat = 23
    private var shown: [DiscoverTodayWords.Verdict] = []
    private var columns = 1
    private var lines: [(by: NSTextField, said: NSTextField)] = []

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ verdicts: [DiscoverTodayWords.Verdict], columns: Int) {
        guard verdicts != shown || columns != self.columns else { return }
        (shown, self.columns) = (verdicts, columns)
        while lines.count < verdicts.count {
            let (by, said) = (MacDiscoverText.label(12.5, .regular, .white.withAlphaComponent(0.66)), MacDiscoverText.label(12.5, .semibold, .white))
            said.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
            for label in [by, said] {
                label.setAccessibilityElement(false)
                addSubview(label)
            }
            lines.append((by, said))
        }
        for (place, line) in lines.enumerated() {
            for label in [line.by, line.said] { label.isHidden = place >= verdicts.count }
            guard place < verdicts.count else { continue }
            line.by.stringValue = verdicts[place].by
            line.said.stringValue = verdicts[place].said
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard !shown.isEmpty else { return }
        let isReversed = userInterfaceLayoutDirection == .rightToLeft
        let gap: CGFloat = columns > 1 ? 28 : 0
        let width = (bounds.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let perColumn = (shown.count + columns - 1) / columns
        let tall = MacDiscoverText.height(.systemFont(ofSize: 12.5))
        for place in shown.indices {
            let start = CGFloat(place / perColumn) * (width + gap)
            let y = CGFloat(place % perColumn) * Self.lineHeight + (Self.lineHeight - tall) / 2
            let said = MacDiscoverText.width(of: lines[place].said)
            let left = isReversed ? bounds.width - start - width : start
            lines[place].by.place(x: isReversed ? left + said + 10 : left, y: y, width: width - said - 10, height: tall)
            lines[place].said.place(x: isReversed ? left : left + width - said, y: y, width: said, height: tall)
        }
    }
}
