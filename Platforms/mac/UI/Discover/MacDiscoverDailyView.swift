import AppKit
import FlaccyCore

/// Today's album on the Mac's Home: Discover's card lying low, its words beside its cover. `Discover.Banner` says what stands
/// where, so with room to spare it goes on to how the album's story begins and what the critics gave it.
final class MacDiscoverDailyView: MacDiscoverTile {

    private static let radius: CGFloat = 22
    private static let indent: CGFloat = 24
    private static let onCover: CGFloat = 7

    private let ground = MacDiscoverGround()
    private let cover = MacDiscoverCoverView(radius: 12, hasShadow: true)
    private let badge = MacDiscoverScoreBadge()
    private let score = MacDiscoverScoreView(isTrailing: true)
    private let titleLabel = MacDiscoverText.label(20, .bold, .white, lines: 2)
    private let artistLabel = MacDiscoverText.label(14.5, .medium, .white.withAlphaComponent(0.86))
    private let reasonIcon = NSImageView()
    private let reasonLabel = MacDiscoverText.label(13, .semibold, .white, lines: 2)
    private let factsLabel = MacDiscoverText.label(13, .medium, .white.withAlphaComponent(0.72))
    private let storyLabel = MacDiscoverText.label(13.5, .regular, .white.withAlphaComponent(0.8), lines: 2)
    private let actions = MacDiscoverActionRow()
    private var words: DiscoverTodayWords?
    private var album: Discover.Album?

    /// Called when there is room for the album's story and none is told yet.
    var onRoomForStory: (() -> Void)?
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
        reasonIcon.contentTintColor = .white
        reasonIcon.imageScaling = .scaleNone
        for view in [ground, cover, badge, score, titleLabel, artistLabel, reasonIcon, reasonLabel, factsLabel, storyLabel, actions] { addSubview(view) }
        for part in [titleLabel, artistLabel, reasonIcon, reasonLabel, factsLabel, storyLabel] { part.setAccessibilityElement(false) }
        cover.cast(0.4)
        cover.onPicture = { [weak self] picture in self?.ground.take(picture) }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var isButton: Bool { false }
    override var ringRadius: CGFloat { Self.radius }

    /// The card answers for itself as one button, and the buttons on it stand beside it.
    override func accessibilityChildren() -> [Any]? { [actions] }

    /// How tall the card is on a page that leaves it `width`.
    static func height(in width: CGFloat) -> CGFloat {
        Discover.Banner(width: width, hasStory: false, hasScore: false).height
    }

    func show(_ words: DiscoverTodayWords, of album: Discover.Album) {
        ground.show(album.colour, isAnother: album.id != self.album?.id)
        self.album = album
        cover.show(album, side: Discover.Banner.widestCover)
        actions.show(words.place, canPreview: words.canPreview, isPreviewing: words.isPreviewing)
        guard words != self.words else { return }
        self.words = words
        titleLabel.stringValue = words.title
        artistLabel.stringValue = words.artist
        reasonLabel.stringValue = words.reason
        reasonIcon.image = MacSymbolImage.configured(words.isTheirs ? "headphones" : "chart.line.uptrend.xyaxis", pointSize: 13, weight: .semibold)
        factsLabel.stringValue = words.facts.joinedByDots()
        storyLabel.stringValue = words.story
        badge.score = words.score
        score.show(words.score, reviews: words.reviews)
        setAccessibilityLabel(words.spoken)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = ThemeShape.radius(Self.radius)
        CATransaction.commit()
        ground.frame = bounds
        guard let words, bounds.width > 260 else { return }
        let banner = Discover.Banner(width: bounds.width, hasStory: !words.story.isEmpty, hasScore: words.score > 0)
        put(cover, banner.pad, banner.pad, banner.cover, banner.cover)
        layWords(banner)
        laySides(banner, hasScore: words.score > 0)
        if words.story.isEmpty, Discover.Banner(width: bounds.width, hasStory: true, hasScore: words.score > 0).story != nil { onRoomForStory?() }
    }

    /// The words from the top down, as many of them as leave the buttons their place.
    private func layWords(_ banner: Discover.Banner) {
        titleLabel.font = .systemFont(ofSize: banner.isFlat ? 20 : 17, weight: .bold)
        reasonLabel.wrap(atMost: banner.isFlat ? 1 : 2)
        let (x, width) = (banner.words.start, banner.words.width)
        let foot = banner.pad + banner.cover
        let low = banner.isFlat ? foot - MacDiscoverActionRow.height : foot + 14
        var y = stack(titleLabel, at: x, banner.pad, width, gap: 2)
        y = stack(artistLabel, at: x, y, width, gap: 5)
        put(reasonIcon, x, y, Self.indent - 6, MacDiscoverText.height(reasonLabel.font))
        y = stack(reasonLabel, at: x + Self.indent, y, width - Self.indent, gap: 3)
        let facts = MacDiscoverText.height(factsLabel.font)
        factsLabel.isHidden = y + facts > (banner.isFlat ? low - 4 : foot)
        put(factsLabel, x, y, width, facts)
        put(actions, banner.buttons, low, min(actions.width, bounds.width - banner.buttons - banner.pad), MacDiscoverActionRow.height)
    }

    /// The score and how the story begins where there is a place for them, or else the score on the cover.
    private func laySides(_ banner: Discover.Banner, hasScore: Bool) {
        badge.isHidden = !hasScore || banner.score != nil
        score.isHidden = !hasScore || banner.score == nil
        storyLabel.isHidden = banner.story == nil
        put(badge, banner.pad + Self.onCover, banner.pad + banner.cover - Self.onCover - MacDiscoverScoreBadge.height, badge.width, MacDiscoverScoreBadge.height)
        if let span = banner.score { put(score, span.start, banner.pad, span.width, MacDiscoverScoreView.height) }
        guard let span = banner.story else { return }
        storyLabel.maximumNumberOfLines = max(Int(banner.cover / MacDiscoverText.height(storyLabel.font)), 1)
        put(storyLabel, span.start, banner.pad, span.width, min(MacDiscoverText.height(of: storyLabel, in: span.width), banner.cover))
    }

    override func stateDidChange() {
        cover.cast(isHovered ? 1 : 0.4)
        ground.isLit = isHovered
        alphaValue = isPressed ? 0.9 : 1
    }
}

/// What stands on the Mac's Home until the first album is picked: what Discover is for, and the way there.
final class MacDiscoverInvitationView: MacHomeSurfaceView {

    static let height: CGFloat = 76
    private static let symbolSide: CGFloat = 48

    init() {
        super.init(cornerRadius: 14)
        let symbol = NSImageView(image: MacSymbolImage.configured(SidebarSection.discover.symbolName, pointSize: 20, weight: .semibold) ?? NSImage())
        symbol.contentTintColor = .flaccyAccent
        symbol.imageScaling = .scaleNone
        symbol.wantsLayer = true
        symbol.layer?.cornerRadius = 12
        symbol.layer?.cornerCurve = .continuous
        symbol.layer?.backgroundColor = NSColor.flaccyAccent.withAlphaComponent(0.16).cgColor
        let title = MacDiscoverText.label(15, .semibold)
        title.stringValue = DiscoverCopy.claim
        let detail = MacDiscoverText.label(13, .regular, .secondaryLabelColor)
        detail.stringValue = DiscoverCopy.invitation
        let words = NSStackView(views: [title, detail])
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 2
        words.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let chevron = NSImageView(image: MacSymbolImage.configured("chevron.forward", pointSize: 12, weight: .semibold) ?? NSImage())
        chevron.contentTintColor = .tertiaryLabelColor
        for view in [symbol, words, chevron] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            symbol.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            symbol.widthAnchor.constraint(equalToConstant: Self.symbolSide),
            symbol.heightAnchor.constraint(equalToConstant: Self.symbolSide),
            words.leadingAnchor.constraint(equalTo: symbol.trailingAnchor, constant: 14),
            words.trailingAnchor.constraint(lessThanOrEqualTo: chevron.leadingAnchor, constant: -14),
            chevron.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
        ] + [symbol, words, chevron].map { $0.centerYAnchor.constraint(equalTo: centerYAnchor) })
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(DiscoverCopy.claim) \(DiscoverCopy.invitation)")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }

    override func stateDidChange() {
        alphaValue = isPressed ? 0.8 : 1
    }
}
