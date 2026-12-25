import AppKit
import FlaccyCore

/// Today's album on the Mac: what it is, why it was picked for this person, what the critics gave it and how its story
/// begins, over its own cover in a blur. It lies beside its cover, and stands under it on a stage nearly as tall as it is
/// wide. Across a wide page its story has a column of its own, and what room is left over goes to the critics.
final class MacDiscoverTodayView: MacDiscoverTile {

    /// The sizes its words are set in, and what is left under the artist and under what follows.
    private struct Sizes {
        let title: CGFloat
        let artist: CGFloat
        let reason: CGFloat
        let facts: CGFloat
        let story: CGFloat
        let underArtist: CGFloat
        let underReason: CGFloat

        static let small = Sizes(title: 26, artist: 16, reason: 13, facts: 13, story: 13.5, underArtist: 9, underReason: 10)
        static let large = Sizes(title: 34, artist: 19, reason: 14.5, facts: 14, story: 15, underArtist: 12, underReason: 16)
    }

    /// How tall the card is at least where it has the page's width to itself.
    private static let lying: CGFloat = 300
    private static let pad: CGFloat = 22
    static let radius: CGFloat = 22
    private static let eyebrowSize: CGFloat = 11
    /// What is between the cover of a card that lies and its words.
    private static let besideCover: CGFloat = 26
    private static let gapUnderEyebrow: CGFloat = 8
    private static let gapUnderTitle: CGFloat = 3
    private static let gapOverButtons: CGFloat = 16

    private let ground = MacDiscoverGround()
    private let cover = MacDiscoverCoverView(radius: 12, hasShadow: true)
    private let eyebrow = MacDiscoverText.label(eyebrowSize, .bold, .white.withAlphaComponent(0.72))
    private let titleLabel = MacDiscoverText.label(Sizes.small.title, .bold, .white, lines: 2)
    private let artistLabel = MacDiscoverText.label(Sizes.small.artist, .medium, .white.withAlphaComponent(0.86))
    private let reasonIcon = NSImageView()
    private let reasonLabel = MacDiscoverText.label(Sizes.small.reason, .semibold, .white)
    private let score = MacDiscoverScoreView()
    private let factsLabel = MacDiscoverText.label(Sizes.small.facts, .medium, .white.withAlphaComponent(0.72), lines: 3)
    private let storyLabel = MacDiscoverText.label(Sizes.small.story, .regular, .white.withAlphaComponent(0.8), lines: 2)
    private let verdicts = MacDiscoverVerdictsView()
    private let actions = MacDiscoverActionRow()
    private var words: DiscoverTodayWords?
    private var album: Discover.Album?
    /// The outline that stands in for the words until all of them are there.
    private var veil: MacDiscoverTodayVeil?
    private var patience: Task<Void, Never>?
    /// Whether everything the card will say of the album has been read.
    private var isComplete = false

    /// How long the outline stands at most: a cover or a preview that takes longer comes in by itself.
    private static let patience: Duration = .seconds(2.5)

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
        eyebrow.attributedStringValue = NSAttributedString(string: DiscoverCopy.todaysAlbum.localizedUppercase, attributes: [
            .kern: 0.8, .font: NSFont.systemFont(ofSize: Self.eyebrowSize, weight: .bold), .foregroundColor: NSColor.white.withAlphaComponent(0.72),
        ])
        reasonIcon.contentTintColor = .white
        reasonIcon.imageScaling = .scaleNone
        for view in [ground, cover, eyebrow, titleLabel, artistLabel, reasonIcon, reasonLabel, score, factsLabel, storyLabel, verdicts, actions] { addSubview(view) }
        for label in [eyebrow, titleLabel, artistLabel, reasonIcon, reasonLabel, factsLabel, storyLabel] { label.setAccessibilityElement(false) }
        cover.cast(0.4)
        cover.onPicture = { [weak self] picture in
            self?.ground.take(picture)
            self?.onPicture?(picture)
            self?.settle()
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        dressLabels()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var isButton: Bool { false }
    override var ringRadius: CGFloat { Self.radius }

    /// The card answers for itself as one button, and the buttons on it stand beside it.
    override func accessibilityChildren() -> [Any]? { [actions] }

    private var sizes: Sizes { isLarge ? .large : .small }

    private func dressLabels() {
        titleLabel.font = .systemFont(ofSize: sizes.title, weight: .bold)
        titleLabel.maximumNumberOfLines = isLarge ? 3 : 2
        artistLabel.font = .systemFont(ofSize: sizes.artist, weight: .medium)
        reasonLabel.font = .systemFont(ofSize: sizes.reason, weight: .semibold)
        factsLabel.font = .systemFont(ofSize: sizes.facts, weight: .medium)
        storyLabel.font = .systemFont(ofSize: sizes.story)
    }

    /// How tall a card `width` wide is where it has the page's width to itself: as its words ask for, a name on two lines
    /// where its story stands beside them and `lines` of that story under them where it does not.
    static func lyingHeight(_ width: CGFloat, lines: Int) -> CGFloat {
        let sizes = Sizes.small
        let title = MacDiscoverText.line(sizes.title, .bold)
        let names = MacDiscoverText.line(eyebrowSize, .bold) + title + MacDiscoverText.line(sizes.artist, .medium) + MacDiscoverText.line(sizes.reason, .semibold)
        let gaps = gapUnderEyebrow + gapUnderTitle + sizes.underArtist + 2 * sizes.underReason + gapOverButtons
        let bare = 2 * pad + names + MacDiscoverScoreView.height + gaps + MacDiscoverActionRow.height
        let tall = max(bare + title, lying)
        let room = CGSize(width: width - 2 * pad, height: tall - 2 * pad)
        guard shares(width, cover: lyingCover(in: room, isLarge: false), hasMore: true).aside == nil else { return tall }
        return max(bare + CGFloat(lines) * MacDiscoverText.line(sizes.story), lying)
    }

    private static func lyingCover(in room: CGSize, isLarge: Bool) -> CGFloat {
        min(room.height, room.width * (isLarge ? 0.5 : 0.42)).rounded()
    }

    /// How the words and what goes on from them share the room beside the cover of a card `width` wide.
    private static func shares(_ width: CGFloat, cover: CGFloat, hasMore: Bool) -> Discover.Lying {
        Discover.Lying(start: pad + cover + besideCover, end: width - pad, hasMore: hasMore)
    }

    /// Whether the words stand beside the cover and not under it.
    private var lies: Bool { !isLarge || bounds.width >= bounds.height * 1.35 }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = ThemeShape.radius(Self.radius)
        CATransaction.commit()
        ground.frame = bounds
        veil?.frame = bounds
        let room = bounds.insetBy(dx: Self.pad, dy: Self.pad)
        guard words != nil, room.width > 160, room.height > 160 else { return }
        if lies { layLying(in: room) } else { layStanding(in: room) }
    }

    private func layReason(at x: CGFloat, _ y: CGFloat, _ width: CGFloat, gap: CGFloat) -> CGFloat {
        let tall = MacDiscoverText.height(reasonLabel.font)
        put(reasonIcon, x, y, 18, tall)
        put(reasonLabel, x + 24, y, width - 24, tall)
        return y + tall + gap
    }

    /// On a stage the words have all the room beside the cover, and everywhere while the album has neither a story nor a
    /// second critic.
    private func layLying(in room: NSRect) {
        let side = Self.lyingCover(in: room.size, isLarge: isLarge)
        album.map { cover.show($0, side: side) }
        put(cover, room.minX, room.minY + ((room.height - side) / 2).rounded(), side, side)
        let hasMore = words.map { !$0.story.isEmpty || $0.verdicts.count > 1 } ?? false
        let shares = Self.shares(bounds.width, cover: side, hasMore: hasMore && !isLarge)
        let (x, width) = (shares.words.start, shares.words.width)
        let foot = room.maxY - MacDiscoverActionRow.height
        put(actions, x, foot, min(actions.width, width), MacDiscoverActionRow.height)
        var y = stack(eyebrow, at: x, room.minY, width, gap: Self.gapUnderEyebrow)
        y = stack(titleLabel, at: x, y, width, gap: Self.gapUnderTitle)
        y = stack(artistLabel, at: x, y, width, gap: sizes.underArtist)
        y = layReason(at: x, y, width, gap: sizes.underReason)
        y = layGlance(at: x, y, width)
        if let aside = shares.aside {
            layRest(at: aside.start, room.minY, aside.width, until: room.maxY)
        } else {
            layRest(at: x, y, width, until: foot - Self.gapOverButtons)
        }
    }

    /// The score and beside it what kind of album it is.
    private func layGlance(at x: CGFloat, _ y: CGFloat, _ width: CGFloat) -> CGFloat {
        let start = score.isHidden ? 0 : score.width + 20
        let facts = MacDiscoverText.height(of: factsLabel, in: width - start)
        let tall = max(score.isHidden ? 0 : MacDiscoverScoreView.height, facts)
        guard tall > 0 else { return y }
        put(score, x, y + ((tall - MacDiscoverScoreView.height) / 2).rounded(), score.width, MacDiscoverScoreView.height)
        put(factsLabel, x + start, y + ((tall - facts) / 2).rounded(), width - start, facts)
        return y + tall + sizes.underReason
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

    /// Shows the day's album. Another than before keeps an outline in place of its words until `isComplete` and its cover has
    /// come, and is revealed whole.
    func show(_ words: DiscoverTodayWords, of album: Discover.Album, isComplete: Bool) {
        let isAnother = album.id != self.album?.id
        ground.show(album.colour, isAnother: isAnother)
        self.album = album
        self.isComplete = isComplete
        if isAnother { putVeilUp() }
        defer { settle() }
        actions.show(words.place, canPreview: words.canPreview, isPreviewing: words.isPreviewing)
        guard words != self.words else { return }
        self.words = words
        titleLabel.stringValue = words.title
        artistLabel.stringValue = words.artist
        reasonLabel.stringValue = words.reason
        reasonIcon.image = MacSymbolImage.configured(words.isTheirs ? "headphones" : "chart.line.uptrend.xyaxis", pointSize: 13, weight: .semibold)
        factsLabel.stringValue = words.twoLines
        storyLabel.stringValue = words.story
        score.show(words.score, reviews: words.reviews)
        setAccessibilityLabel(words.spoken)
        needsLayout = true
    }

    /// What the outline stands in for: all but the ground.
    private var contents: [NSView] { subviews.filter { $0 !== ground && $0 !== veil } }

    private func putVeilUp() {
        if veil == nil {
            let fresh = MacDiscoverTodayVeil(isLarge: isLarge) { .white.withAlphaComponent(0.16) }
            fresh.frame = bounds
            addSubview(fresh, positioned: .above, relativeTo: ground)
            veil = fresh
        }
        contents.forEach { $0.alphaValue = 0 }
        patience?.cancel()
        patience = Task { [weak self] in
            try? await Task.sleep(for: Self.patience)
            guard !Task.isCancelled else { return }
            self?.reveal()
        }
    }

    /// Reveals the card once nothing of it is missing.
    private func settle() {
        guard veil != nil, isComplete, cover.picture != nil || album?.art.isEmpty == true else { return }
        reveal()
    }

    private func reveal() {
        patience?.cancel()
        patience = nil
        guard let veil else { return }
        let contents = contents
        self.veil = nil
        layoutSubtreeIfNeeded()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.45
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            contents.forEach { $0.animator().alphaValue = 1 }
            veil.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { veil.removeFromSuperview() }
        }
    }

    override func stateDidChange() {
        cover.cast(isHovered ? 1 : 0.4)
        ground.isLit = isHovered
        alphaValue = isPressed ? 0.9 : 1
    }
}

extension MacDiscoverTodayView {

    /// A part of the card as a block: where it is, read from the left, and how round.
    struct Part {
        let frame: CGRect
        let radius: CGFloat
    }

    /// Where a card of this size has its cover, its words and its buttons.
    static func outline(in size: CGSize, isLarge: Bool) -> [Part] {
        let sizes = isLarge ? Sizes.large : .small
        let room = CGRect(origin: .zero, size: size).insetBy(dx: pad, dy: pad)
        guard room.width > 160, room.height > 160 else { return [] }
        let lies = !isLarge || size.width >= size.height * 1.35
        let side = lies ? lyingCover(in: room.size, isLarge: isLarge) : min(room.height * 0.52, room.width * 0.54).rounded()
        let eyebrow = MacDiscoverText.line(eyebrowSize, .bold)
        let coverTop = lies ? room.minY + ((room.height - side) / 2).rounded() : room.minY + eyebrow + 10
        var parts = [Part(frame: CGRect(x: room.minX, y: coverTop, width: side, height: side), radius: 12)]
        func line(_ height: CGFloat, at y: CGFloat, _ width: CGFloat, from x: CGFloat) {
            let tall = (height * 0.66).rounded()
            parts.append(Part(frame: CGRect(x: x, y: y + (height - tall) / 2, width: width, height: tall), radius: min(tall / 2, 7)))
        }
        let x = lies ? room.minX + side + besideCover : room.minX
        let whole = room.maxX - x
        let width = lies ? min(whole, max(whole * 0.62, 280)) : whole
        line(eyebrow, at: room.minY, min(130, width), from: x)
        if !lies {
            let beside = room.minX + side + 22
            parts.append(Part(frame: CGRect(x: beside, y: coverTop, width: 64, height: 44), radius: 10))
            line(MacDiscoverText.line(sizes.facts), at: coverTop + side - MacDiscoverText.line(sizes.facts), (room.maxX - beside) * 0.7, from: beside)
        }
        var y = lies ? room.minY + eyebrow + gapUnderEyebrow : coverTop + side + 16
        for (height, share, gap) in [
            (MacDiscoverText.line(sizes.title, .bold), 0.72, gapUnderTitle), (MacDiscoverText.line(sizes.artist, .medium), 0.44, sizes.underArtist + sizes.underReason),
        ] {
            line(height, at: y, width * share, from: x)
            y += height + gap
        }
        let foot = room.maxY - MacDiscoverActionRow.height
        let story = MacDiscoverText.line(sizes.story)
        for share in [0.96, 0.9, 0.62] where y + story <= foot - gapOverButtons {
            line(story, at: y, width * share, from: x)
            y += story + 4
        }
        let half = MacDiscoverActionRow.height / 2
        parts.append(Part(frame: CGRect(x: x, y: foot, width: min(150, width * 0.6), height: MacDiscoverActionRow.height), radius: half))
        parts.append(Part(frame: CGRect(x: x + min(150, width * 0.6) + 8, y: foot, width: MacDiscoverActionRow.height, height: MacDiscoverActionRow.height), radius: half))
        return parts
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
            let (by, said) = (MacDiscoverText.label(12.5, .regular, .white.withAlphaComponent(0.72)), MacDiscoverText.label(12.5, .semibold, .white))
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
