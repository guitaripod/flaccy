import FlaccyCore
import MidgarUI
import UIKit

/// Today's album on Home: Discover's card lying low, its words beside its cover. `Discover.Banner` says what stands where, so
/// with room to spare it goes on to how the album's story begins and what the critics gave it. Large text makes it taller.
final class DiscoverDailyView: UIView {

    private struct Fonts {
        let title: UIFont
        let artist: UIFont
        let reason = UIFont.scaled(.footnote, size: 13, weight: .semibold, maxSize: 19)
        let facts = UIFont.scaled(.footnote, size: 13, weight: .medium, maxSize: 19)
        let story = UIFont.scaled(.subheadline, size: 14, weight: .regular, maxSize: 21)

        init(isFlat: Bool) {
            title = .scaled(.title3, size: isFlat ? 21 : 17, weight: .bold, maxSize: isFlat ? 30 : 25)
            artist = .scaled(.subheadline, size: isFlat ? 15 : 14, weight: .medium, maxSize: 21)
        }
    }

    private static let radius: CGFloat = 22
    private static let indent: CGFloat = 23
    private static let onCover: CGFloat = 7

    private let ground = DiscoverGround()
    private let face = DiscoverFace()
    private let cover = DiscoverCoverView(radius: 12)
    private let badge = DiscoverScoreBadge()
    private let score = DiscoverScoreView()
    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    private let reasonIcon = UIImageView()
    private let reasonLabel = UILabel()
    private let factsLabel = UILabel()
    private let storyLabel = UILabel()
    private let actions = DiscoverActionRow()
    private var words: DiscoverTodayWords?
    private var shown: String?
    private var isFlat: Bool?

    var onOpen: (() -> Void)?
    /// Called when there is room for the album's story and none is told yet.
    var onRoomForStory: (() -> Void)?
    var menu: (() -> UIMenu?)? {
        get { face.menu }
        set { face.menu = newValue }
    }
    var onMain: (() -> Void)? {
        get { actions.onMain }
        set { actions.onMain = newValue }
    }
    var onGet: ((UIView) -> Void)? {
        get { actions.onGet }
        set { actions.onGet = newValue }
    }
    var onPreview: (() -> Void)? {
        get { actions.onPreview }
        set { actions.onPreview = newValue }
    }

    init() {
        super.init(frame: .zero)
        overrideUserInterfaceStyle = .dark
        clipsToBounds = true
        layer.themedCornerRadius = Self.radius
        layer.cornerCurve = .continuous
        score.alignment = .trailing
        reasonIcon.tintColor = .white
        reasonIcon.contentMode = .center
        for (label, strength) in [(titleLabel, 1), (artistLabel, 0.86), (reasonLabel, 1), (factsLabel, 0.72), (storyLabel, 0.8)] {
            label.adjustsFontForContentSizeCategory = true
            label.textColor = .white.withAlphaComponent(strength)
        }
        titleLabel.numberOfLines = 2
        for view in [ground, cover, badge, score, titleLabel, artistLabel, reasonIcon, reasonLabel, factsLabel, storyLabel, face, actions] { addSubview(view) }
        face.lifted = self
        face.onHold = { [weak self] isHeld in self?.midgarShowsPress(isHeld) }
        face.addAction(UIAction { [weak self] _ in self?.onOpen?() }, for: .touchUpInside)
        cover.onPicture = { [weak self] picture in self?.ground.take(picture) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var zoomCover: UIView? { cover.zoomCover }

    func show(_ words: DiscoverTodayWords, of album: Discover.Album) {
        ground.show(album.colour, isAnother: album.id != shown)
        shown = album.id
        self.words = words
        cover.show(album, side: Discover.Banner.widestCover)
        titleLabel.text = words.title
        artistLabel.text = words.artist
        reasonLabel.text = words.reason
        reasonIcon.image = UIImage(systemName: words.isTheirs ? "headphones" : "chart.line.uptrend.xyaxis")
        factsLabel.text = words.facts.joinedByDots()
        storyLabel.text = words.story
        score.show(words.score, reviews: words.reviews)
        badge.show(words.score)
        actions.show(words.place, canPreview: words.canPreview, isPreviewing: words.isPreviewing)
        face.accessibilityLabel = words.spoken
        accessibilityElements = [face] + actions.buttons
        setNeedsLayout()
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: size.width, height: lay(size.width) { _, _ in })
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let isReversed = effectiveUserInterfaceLayoutDirection == .rightToLeft
        for view in [ground, face] { view.frame = bounds }
        lay(bounds.width) { view, frame in
            view.frame = isReversed ? CGRect(x: bounds.width - frame.maxX, y: frame.minY, width: frame.width, height: frame.height) : frame
        }
        if words?.story.isEmpty == true, banner(bounds.width, hasStory: true).story != nil { onRoomForStory?() }
    }

    private func banner(_ width: CGFloat, hasStory: Bool) -> Discover.Banner {
        Discover.Banner(width: width, hasStory: hasStory, hasScore: (words?.score ?? 0) > 0)
    }

    private func dress(isFlat: Bool) {
        guard isFlat != self.isFlat else { return }
        self.isFlat = isFlat
        let fonts = Fonts(isFlat: isFlat)
        titleLabel.font = fonts.title
        artistLabel.font = fonts.artist
        reasonLabel.font = fonts.reason
        factsLabel.font = fonts.facts
        storyLabel.font = fonts.story
        reasonLabel.numberOfLines = isFlat ? 1 : 2
        reasonIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: fonts.reason, scale: .small)
    }

    /// Lays the card out `width` wide, giving each part its frame counted from the leading edge, and answers how tall it is.
    @discardableResult
    private func lay(_ width: CGFloat, _ put: (UIView, CGRect) -> Void) -> CGFloat {
        let banner = banner(width, hasStory: words?.story.isEmpty == false)
        dress(isFlat: banner.isFlat)
        let (pad, side, start, room) = (banner.pad, banner.cover, banner.words.start, banner.words.width)
        put(cover, CGRect(x: pad, y: pad, width: side, height: side))
        var y = pad
        let lines: [(label: UILabel, indent: CGFloat, gap: CGFloat)] = [(titleLabel, 0, 3), (artistLabel, 0, 6), (reasonLabel, Self.indent, 4)]
        for (label, indent, gap) in lines {
            let height = Self.height(of: label, in: room - indent)
            put(label, CGRect(x: start + indent, y: y, width: room - indent, height: height))
            if label === reasonLabel { put(reasonIcon, CGRect(x: start, y: y, width: Self.indent - 5, height: label.font.lineHeight)) }
            y += height + gap
        }
        let facts = Self.height(of: factsLabel, in: room)
        let fits = y + facts <= pad + side - (banner.isFlat ? DiscoverActionRow.height + 6 : 0)
        put(factsLabel, CGRect(x: start, y: y, width: room, height: fits ? facts : 0))
        let low = banner.isFlat ? max(pad + side - DiscoverActionRow.height, y + 6) : max(pad + side, y) + 14
        let own = actions.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
        put(actions, CGRect(x: banner.buttons, y: low, width: min(own, banner.isFlat ? room : width - 2 * pad), height: DiscoverActionRow.height))
        let foot = low + DiscoverActionRow.height
        laySides(banner, until: foot, put)
        return foot + pad
    }

    /// The score and how the story begins where there is a place for them, or else the score on the cover.
    private func laySides(_ banner: Discover.Banner, until foot: CGFloat, _ put: (UIView, CGRect) -> Void) {
        let hasScore = (words?.score ?? 0) > 0
        badge.isHidden = !hasScore || banner.score != nil
        score.isHidden = !hasScore || banner.score == nil
        storyLabel.isHidden = banner.story == nil
        if let span = banner.score {
            put(score, CGRect(x: span.start, y: banner.pad, width: span.width, height: score.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height))
        } else if hasScore {
            let own = badge.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
            put(badge, CGRect(x: banner.pad + Self.onCover, y: banner.pad + banner.cover - Self.onCover - own.height, width: own.width, height: own.height))
        }
        if let span = banner.story {
            storyLabel.numberOfLines = max(Int((foot - banner.pad) / storyLabel.font.lineHeight), 1)
            put(storyLabel, CGRect(x: span.start, y: banner.pad, width: span.width, height: Self.height(of: storyLabel, in: span.width)))
        }
    }

    private static func height(of label: UILabel, in width: CGFloat) -> CGFloat {
        label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up)
    }
}

/// What stands on Home until the first album is picked: what Discover is for, and the way there.
final class DiscoverInvitationView: UIControl {

    private static let symbolSide: CGFloat = 52
    private static let pad: CGFloat = 14
    var onOpen: (() -> Void)?

    init() {
        super.init(frame: .zero)
        backgroundColor = .flaccyLabel.withAlphaComponent(0.08)
        layer.themedCornerRadius = 22
        layer.cornerCurve = .continuous
        let row = UIStackView(arrangedSubviews: [symbol, words, chevron])
        row.spacing = 14
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: Self.pad), row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.pad),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.pad), row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.pad - 2),
        ])
        highlightsUnderPointer(cornerRadius: 22)
        addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.onOpen?()
        }, for: .touchUpInside)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = "\(DiscoverCopy.claim) \(DiscoverCopy.invitation)"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { midgarShowsPress(isHighlighted) }
    }

    private var symbol: UIView {
        let icon = UIImageView(image: UIImage(systemName: FlaccySidebarOutline.discover.symbol))
        icon.contentMode = .center
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        icon.backgroundColor = .tintColor.withAlphaComponent(0.16)
        icon.layer.cornerRadius = 13
        icon.layer.cornerCurve = .continuous
        NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: Self.symbolSide), icon.heightAnchor.constraint(equalToConstant: Self.symbolSide)])
        return icon
    }

    private var words: UIView {
        let (title, detail) = (UILabel(), UILabel())
        title.text = DiscoverCopy.claim
        title.font = .scaled(.headline, size: 17, weight: .semibold, maxSize: 25)
        detail.text = DiscoverCopy.invitation
        detail.font = .scaled(.subheadline, size: 14, weight: .regular, maxSize: 21)
        detail.textColor = .flaccySecondaryLabel
        for label in [title, detail] {
            label.numberOfLines = 0
            label.adjustsFontForContentSizeCategory = true
        }
        let column = UIStackView(arrangedSubviews: [title, detail])
        column.axis = .vertical
        column.spacing = 2
        return column
    }

    private var chevron: UIView {
        let icon = UIImageView(image: UIImage(systemName: "chevron.forward"))
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)
        icon.tintColor = .flaccyTertiaryLabel
        icon.keepOwnWidth()
        return icon
    }
}
