import FlaccyCore
import MidgarUI
import UIKit

/// Today's album: what it is, why it was picked for this person, what the critics gave it and how its story begins, over
/// its own cover in a blur. It stands on a phone, lies beside its cover where there is room, its story in a column of its
/// own across a wide page, and fills its part of a stage. Across the fold of an iPhone Duo it has its cover on one page and
/// its words on the other.
final class DiscoverTodayView: UIView {

    struct Stance: Hashable {
        /// Whether the words stand beside the cover and not under it.
        let lies: Bool
        let isLarge: Bool
        let cover: CGFloat
        /// Whether its story and the critics stand beside the words and not under them.
        let hasAside: Bool
        /// Whether it lies on a page too low for a story, which has no lines to give up for a name on two.
        let isLow: Bool
        /// Whether a low one is wide enough for the number of reviews beside the score, which makes it lower still.
        let isFlat: Bool
        /// The fold it lies across, from its leading edge.
        let fold: ClosedRange<CGFloat>?

        /// The stance that uses `size` best. On a stage nearly as tall as it is wide the album stands, so the cover and the
        /// critics share the top and the words have the whole width.
        init(in size: CGSize, on front: Discover.Front, fold: ClosedRange<CGFloat>?) {
            let room = size.height - 2 * DiscoverTodayView.pad
            isLarge = front.hasStage
            self.fold = fold
            if let fold {
                (lies, hasAside, isLow, isFlat) = (true, false, false, false)
                cover = min(room, fold.lowerBound - 2 * DiscoverTodayView.pad - DiscoverTodayView.leastGlance)
                return
            }
            lies = isLarge ? size.width >= size.height * 1.35 : front.lies
            let wide = lies ? min(room, size.width * (isLarge ? 0.55 : 0.5)) : isLarge ? min(size.height * 0.5, size.width * 0.52) : DiscoverTodayView.standingCover(in: size.width)
            hasAside = lies && !isLarge && DiscoverTodayView.shares(size.width, cover: wide, hasMore: true).aside != nil
            isLow = lies && !isLarge && !hasAside && front.lines == 0
            isFlat = isLow && size.width >= DiscoverTodayView.leastFlat
            cover = isLow ? DiscoverTodayView.lowCover(in: CGSize(width: size.width, height: size.height)) : wide
        }
    }

    private struct Fonts {
        let eyebrow: UIFont
        let title: UIFont
        let artist: UIFont
        let reason: UIFont
        let story: UIFont

        init(isLarge: Bool, traits: UITraitCollection? = nil) {
            eyebrow = .scaled(.caption1, size: 12, weight: .bold, maxSize: 17, compatibleWith: traits)
            title = .scaled(.title1, size: isLarge ? 34 : 25, weight: .bold, maxSize: isLarge ? 46 : 36, compatibleWith: traits)
            artist = .scaled(.headline, size: isLarge ? 20 : 17, weight: .medium, maxSize: isLarge ? 28 : 25, compatibleWith: traits)
            reason = .scaled(.subheadline, size: isLarge ? 15 : 14, weight: .semibold, maxSize: 21, compatibleWith: traits)
            story = .scaled(.body, size: isLarge ? 16 : 15, weight: .regular, maxSize: 23, compatibleWith: traits)
        }
    }

    fileprivate static let pad: CGFloat = 18
    static let radius: CGFloat = 24
    /// How tall the card is at least where it lies across the page without a stage.
    private static let lying: CGFloat = 300
    /// What is between the cover of a card that lies and its words.
    private static let besideCover: CGFloat = 22
    /// How much taller than their lines the rows of its words may be together: each ends on a whole pixel, and the reason's
    /// icon stands a little over its line.
    private static let slack: CGFloat = 5
    private static let gapUnderEyebrow: CGFloat = 10
    private static let gapUnderCover: CGFloat = 14
    private static let gapOverButtons: CGFloat = 14
    private static let gapUnderScore: CGFloat = 14
    private static let gapUnderVerdicts: CGFloat = 8
    /// What is between the score of a card that lies and the facts beside it.
    private static let besideScore: CGFloat = 18
    /// What is between two parts of the words of a small card that lies.
    private static let gapWhereItLies: CGFloat = 8
    private static let gapUnderTitle: CGFloat = 2
    private static let gapUnderStory: CGFloat = 14
    private static let storyLines: CGFloat = 3
    /// How far a name and a reason may shrink to stay whole.
    private static let smallest: CGFloat = 0.8
    /// The narrowest cover with room for the critics' names beside it.
    private static let leastForVerdicts: CGFloat = 200
    /// How wide the score and the facts are at least between the cover and a fold, and how wide the words are after it.
    fileprivate static let leastGlance: CGFloat = 128
    private static let leastAfterFold: CGFloat = 280
    /// The narrowest low card with the number of reviews beside the score.
    fileprivate static let leastFlat: CGFloat = 620

    let stance: Stance
    private let ground = DiscoverGround()
    private let face = DiscoverFace()
    private let cover = DiscoverCoverView(radius: 12)
    private let score = DiscoverScoreView()
    private let verdicts = DiscoverVerdictsView()
    private let eyebrow = UILabel()
    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    private let factsLabel = UILabel()
    private let reasonIcon = UIImageView()
    private let reasonLabel = UILabel()
    private let storyLabel = DiscoverStoryLabel()
    private let actions = DiscoverActionRow()
    /// What stands beside a standing cover.
    private var glance: UIStackView?
    /// How wide the words are beside the cover of a card that lies, and the column beside them.
    private var widths: (words: NSLayoutConstraint, aside: NSLayoutConstraint)?
    private var critics: [DiscoverTodayWords.Verdict] = []
    /// What is known of the album, and how long it is.
    private var facts: [[String]] = []
    /// Why it was picked, in a sentence and in fewer words.
    private var reasons = (whole: "", short: "")
    /// The card's size and that of its text when the words were last fitted.
    private var fitted: [CGFloat] = []
    private var shown: String?
    /// The outline that stands in for the words until all of them are there.
    private var veil: DiscoverTodayVeil?
    private var patience: Task<Void, Never>?
    /// Whether everything the card will say of the album has been read.
    private var isComplete = false

    /// How long the outline stands at most: a cover or a preview that takes longer comes in by itself.
    private static let patience: Duration = .seconds(2.5)

    /// Called once the words of an album are on the card.
    var onReveal: (() -> Void)?
    var onOpen: (() -> Void)?
    /// Called with the cover once it is there, for the page to take its colour from.
    var onPicture: ((UIImage) -> Void)? {
        didSet { cover.image.map { onPicture?($0) } }
    }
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

    init(_ stance: Stance) {
        self.stance = stance
        super.init(frame: .zero)
        overrideUserInterfaceStyle = .dark
        clipsToBounds = true
        layer.cornerRadius = Self.radius
        layer.cornerCurve = .continuous
        dressLabels()
        arrange()
        face.lifted = self
        face.onHold = { [weak self] isHeld in self?.midgarShowsPress(isHeld) }
        face.addAction(UIAction { [weak self] _ in self?.onOpen?() }, for: .touchUpInside)
        cover.onPicture = { [weak self] picture in
            self?.ground.take(picture)
            self?.onPicture?(picture)
            self?.settle()
        }
        accessibilityElements = [face, actions]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit { patience?.cancel() }

    var zoomCover: UIView? { cover.zoomCover }

    /// How wide the cover of a card that stands on a phone is, `width` being the card's own.
    fileprivate static func standingCover(in width: CGFloat) -> CGFloat {
        min(max(width * 0.48, 140), 230).rounded()
    }

    /// How tall a card `width` wide is where it stands: its cover, a name on two lines and three lines of its story. A phone
    /// with less `room` between its bars gets fewer lines, so the buttons stay in sight, and no story where one line is left.
    static func standingHeight(width: CGFloat, room: CGFloat, traits: UITraitCollection) -> CGFloat {
        let fonts = Fonts(isLarge: false, traits: traits)
        let words = fonts.eyebrow.lineHeight + 2 * fonts.title.lineHeight + fonts.artist.lineHeight + fonts.reason.lineHeight
        let gaps = gapUnderEyebrow + gapUnderCover + 2 + 8 + 8 + gapOverButtons
        let bare = 2 * pad + standingCover(in: width) + words + gaps + DiscoverActionRow.height
        let lines = min(((room - bare) / fonts.story.lineHeight).rounded(.down), storyLines)
        return (bare + (lines < DiscoverStoryLabel.fewestLines ? 0 : lines) * fonts.story.lineHeight).rounded(.up)
    }

    /// How wide the cover of a card that lies on a low page is: as tall as the card, unless its words need the room.
    fileprivate static func lowCover(in size: CGSize) -> CGFloat {
        min(size.height - 2 * pad, (size.width * 0.4).rounded())
    }

    /// How tall a card `width` wide is where it lies without a stage: as its words ask for, a name on two lines where its
    /// story stands beside them and `lines` of that story under them where it does not. With none of it the card is as tall
    /// as `name` needs.
    static func lyingHeight(width: CGFloat, lines: Int, name: String, traits: UITraitCollection) -> CGFloat {
        let fonts = Fonts(isLarge: false, traits: traits)
        let score = DiscoverScoreView.height(traits, isFlat: lines == 0 && width >= leastFlat)
        let words = fonts.eyebrow.lineHeight + fonts.title.lineHeight + fonts.artist.lineHeight + fonts.reason.lineHeight + score
        let gaps = (lines == 0 ? 3 : 4) * gapWhereItLies + gapUnderTitle + gapOverButtons + slack
        let bare = 2 * pad + words + gaps + DiscoverActionRow.height
        let tall = max(bare + fonts.title.lineHeight, lying).rounded(.up)
        guard shares(width, cover: min(tall - 2 * pad, width / 2), hasMore: true).aside == nil else { return tall }
        guard lines == 0 else { return max(bare + CGFloat(lines) * fonts.story.lineHeight, lying).rounded(.up) }
        let low = bare.rounded(.up)
        let isWhole = standsOnOneLine(name, in: CGSize(width: width, height: low), fonts.title)
        return isWhole ? low : (bare + fonts.title.lineHeight).rounded(.up)
    }

    /// The fold a card `width` wide lies across, unless one of its pages is too narrow for what it would hold.
    static func meets(_ fold: ClosedRange<CGFloat>, in width: CGFloat) -> ClosedRange<CGFloat>? {
        fold.lowerBound >= 2 * pad + standingCover(in: 0) + leastGlance && width - pad - fold.upperBound >= leastAfterFold ? fold : nil
    }

    /// How tall a card is that lies across a fold: as tall as one that lies, unless large text asks for more.
    static func openHeight(traits: UITraitCollection) -> CGFloat {
        let fonts = Fonts(isLarge: false, traits: traits)
        let words = fonts.eyebrow.lineHeight + 2 * fonts.title.lineHeight + fonts.artist.lineHeight + fonts.reason.lineHeight
        let gaps = 3 * gapWhereItLies + gapUnderTitle + gapOverButtons + slack
        return max(2 * pad + words + gaps + storyLines * fonts.story.lineHeight + DiscoverActionRow.height, lying).rounded(.up)
    }

    /// Whether `name` stands whole on one line of a card `size` big that lies on a low page, drawn no smaller than a name may
    /// be.
    private static func standsOnOneLine(_ name: String, in size: CGSize, _ font: UIFont) -> Bool {
        let room = shares(size.width, cover: lowCover(in: size), hasMore: false).words.width
        return (name as NSString).size(withAttributes: [.font: font]).width * smallest <= room
    }

    /// How the words and what goes on from them share the room beside the cover of a card `width` wide.
    fileprivate static func shares(_ width: CGFloat, cover: CGFloat, hasMore: Bool) -> Discover.Lying {
        Discover.Lying(start: pad + cover + besideCover, end: width - pad, hasMore: hasMore)
    }

    private func dressLabels() {
        let fonts = Fonts(isLarge: stance.isLarge)
        for (label, font, strength) in [
            (eyebrow, fonts.eyebrow, 0.72), (titleLabel, fonts.title, 1), (artistLabel, fonts.artist, 0.86),
            (factsLabel, fonts.reason, 0.72), (reasonLabel, fonts.reason, 1), (storyLabel, fonts.story, 0.8),
        ] {
            label.font = font
            label.adjustsFontForContentSizeCategory = true
            label.textColor = .white.withAlphaComponent(strength)
        }
        eyebrow.attributedText = NSAttributedString(string: DiscoverCopy.todaysAlbum.localizedUppercase, attributes: [.kern: 0.8])
        titleLabel.numberOfLines = stance.isLarge ? 3 : 2
        reasonLabel.numberOfLines = 2
        for label in [titleLabel, reasonLabel] {
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = Self.smallest
        }
        factsLabel.numberOfLines = 0
        factsLabel.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        storyLabel.setContentCompressionResistancePriority(.fittingSizeLevel, for: .vertical)
        storyLabel.setContentHuggingPriority(.defaultHigh, for: .vertical)
        reasonIcon.tintColor = .white
        reasonIcon.setContentHuggingPriority(.required, for: .horizontal)
        reasonIcon.setContentCompressionResistancePriority(.required, for: .horizontal)
        for label in [titleLabel, artistLabel] { label.setContentCompressionResistancePriority(.required, for: .vertical) }
        reasonLabel.setContentCompressionResistancePriority(.defaultHigh, for: .vertical)
    }

    private func arrange() {
        for view in [ground, cover, face, actions] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([ground, face].flatMap { view in
            [
                view.topAnchor.constraint(equalTo: topAnchor), view.leadingAnchor.constraint(equalTo: leadingAnchor),
                view.trailingAnchor.constraint(equalTo: trailingAnchor), view.bottomAnchor.constraint(equalTo: bottomAnchor),
            ]
        } + [
            cover.widthAnchor.constraint(equalToConstant: stance.cover),
            cover.heightAnchor.constraint(equalTo: cover.widthAnchor),
            cover.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.pad),
            actions.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Self.pad),
            actions.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.pad),
        ])
        if let fold = stance.fold { arrange(across: fold) } else if stance.lies { arrangeLying() } else { arrangeStanding() }
        bringSubviewToFront(actions)
    }

    private var reasonRow: UIStackView {
        let row = UIStackView(arrangedSubviews: [reasonIcon, reasonLabel])
        row.spacing = 6
        row.alignment = .firstBaseline
        return row
    }

    private func column(_ views: [UIView]) -> UIStackView {
        let column = UIStackView(arrangedSubviews: views)
        column.axis = .vertical
        column.alignment = .fill
        column.isUserInteractionEnabled = false
        column.translatesAutoresizingMaskIntoConstraints = false
        insertSubview(column, belowSubview: face)
        return column
    }

    /// What is known of the album at a glance, as tall as the cover it stands beside.
    private func glanceBesideCover() -> UIStackView {
        let glance = column([score, verdicts, UIView(), factsLabel])
        glance.setCustomSpacing(Self.gapUnderScore, after: score)
        glance.setCustomSpacing(Self.gapUnderVerdicts, after: verdicts)
        NSLayoutConstraint.activate([
            glance.leadingAnchor.constraint(equalTo: cover.trailingAnchor, constant: Self.pad),
            glance.topAnchor.constraint(equalTo: cover.topAnchor),
            glance.bottomAnchor.constraint(equalTo: cover.bottomAnchor),
        ])
        self.glance = glance
        return glance
    }

    /// The cover and beside it what is known of the album at a glance; the words under both.
    private func arrangeStanding() {
        let top = column([eyebrow])
        let glance = glanceBesideCover()
        let reason = reasonRow
        let words = column([titleLabel, artistLabel, reason, storyLabel, UIView()])
        words.setCustomSpacing(2, after: titleLabel)
        words.setCustomSpacing(8, after: artistLabel)
        words.setCustomSpacing(8, after: reason)
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: topAnchor, constant: Self.pad),
            top.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.pad),
            top.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.pad),
            cover.topAnchor.constraint(equalTo: top.bottomAnchor, constant: Self.gapUnderEyebrow),
            glance.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.pad),
            words.topAnchor.constraint(equalTo: cover.bottomAnchor, constant: Self.gapUnderCover),
            words.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.pad),
            words.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.pad),
            words.bottomAnchor.constraint(equalTo: actions.topAnchor, constant: -Self.gapOverButtons),
            actions.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.pad),
        ])
    }

    /// The cover and what is known at a glance on the page before the fold, the words and the buttons on the one after it.
    private func arrange(across fold: ClosedRange<CGFloat>) {
        let glance = glanceBesideCover()
        let reason = reasonRow
        let words = column([eyebrow, titleLabel, artistLabel, reason, storyLabel, UIView()])
        words.setCustomSpacing(Self.gapWhereItLies, after: eyebrow)
        words.setCustomSpacing(Self.gapUnderTitle, after: titleLabel)
        for part in [artistLabel, reason] { words.setCustomSpacing(Self.gapWhereItLies, after: part) }
        NSLayoutConstraint.activate([
            cover.centerYAnchor.constraint(equalTo: centerYAnchor),
            glance.trailingAnchor.constraint(equalTo: leadingAnchor, constant: fold.lowerBound),
            words.topAnchor.constraint(equalTo: topAnchor, constant: Self.pad),
            words.leadingAnchor.constraint(equalTo: leadingAnchor, constant: fold.upperBound),
            words.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.pad),
            words.bottomAnchor.constraint(equalTo: actions.topAnchor, constant: -Self.gapOverButtons),
            actions.leadingAnchor.constraint(equalTo: words.leadingAnchor),
        ])
    }

    private func arrangeLying() {
        let reason = reasonRow
        score.isFlat = stance.isFlat
        let glance = UIStackView(arrangedSubviews: [score, factsLabel, UIView()])
        glance.spacing = Self.besideScore
        glance.setCustomSpacing(0, after: factsLabel)
        glance.alignment = .center
        let words = column([eyebrow, titleLabel, artistLabel, reason, glance] + (stance.hasAside ? [] : [storyLabel]) + [UIView()])
        words.setCustomSpacing(Self.gapWhereItLies, after: eyebrow)
        words.setCustomSpacing(Self.gapUnderTitle, after: titleLabel)
        words.setCustomSpacing(Self.gapWhereItLies, after: artistLabel)
        words.setCustomSpacing(stance.isLarge ? 14 : Self.gapWhereItLies, after: reason)
        words.setCustomSpacing(stance.isLarge ? 14 : stance.isLow ? 0 : Self.gapWhereItLies, after: glance)
        NSLayoutConstraint.activate([
            cover.centerYAnchor.constraint(equalTo: centerYAnchor),
            words.topAnchor.constraint(equalTo: topAnchor, constant: Self.pad),
            words.leadingAnchor.constraint(equalTo: cover.trailingAnchor, constant: Self.besideCover),
            words.bottomAnchor.constraint(equalTo: actions.topAnchor, constant: -Self.gapOverButtons),
            actions.leadingAnchor.constraint(equalTo: words.leadingAnchor),
        ])
        guard stance.hasAside else {
            words.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.pad).isActive = true
            return
        }
        let aside = column([storyLabel, verdicts, UIView()])
        aside.setCustomSpacing(Self.gapUnderStory, after: storyLabel)
        let widths = (words: words.widthAnchor.constraint(equalToConstant: 0), aside: aside.widthAnchor.constraint(equalToConstant: 0))
        for width in [widths.words, widths.aside] { width.priority = .almostRequired }
        self.widths = widths
        NSLayoutConstraint.activate([
            aside.topAnchor.constraint(equalTo: topAnchor, constant: Self.pad),
            aside.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.pad),
            aside.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.pad),
            widths.words, widths.aside,
        ])
    }

    /// Shows the day's album. One that `isAwaited` keeps an outline in place of its words until `isComplete` and its cover has
    /// come, and is revealed whole.
    func show(_ words: DiscoverTodayWords, of album: Discover.Album, isAwaited: Bool, isComplete: Bool) {
        let isAnother = album.id != shown
        let wasVeiled = veil != nil
        ground.show(album.colour, isAnother: isAnother)
        shown = album.id
        self.isComplete = false
        if isAnother, isAwaited { putVeilUp() } else if isAnother { reveal(animated: false) }
        cover.show(album, side: stance.cover)
        if !isAnother, veil == nil { fadeNews(words) }
        titleLabel.text = words.title
        artistLabel.text = words.artist
        reasonLabel.text = words.reason
        reasons = (words.reason, words.shortReason)
        reasonIcon.image = UIImage(systemName: words.isTheirs ? "headphones" : "chart.line.uptrend.xyaxis")
        storyLabel.text = words.story
        storyLabel.isHidden = words.story.isEmpty
        score.show(words.score, reviews: words.reviews)
        critics = words.verdicts
        if !stance.hasAside {
            let hasRoom = stance.fold == nil && stance.cover >= Self.leastForVerdicts
            verdicts.show(critics, most: hasRoom ? Int((stance.cover - 150) / DiscoverVerdictsView.lineHeight) : 0)
        }
        facts = [words.facts, words.length]
        factsLabel.text = glance == nil ? words.twoLines : facts.joined().joined(separator: "\n")
        fitted = []
        setNeedsLayout()
        actions.show(words.place, canPreview: words.canPreview, isPreviewing: words.isPreviewing)
        face.accessibilityLabel = words.spoken
        accessibilityElements = [face] + actions.buttons
        self.isComplete = isComplete
        settle(animated: wasVeiled)
    }

    /// What the outline stands in for: all but the ground and what a finger presses.
    private var contents: [UIView] { subviews.filter { $0 !== ground && $0 !== face && $0 !== veil } }

    private func putVeilUp() {
        if veil == nil {
            let fresh = DiscoverTodayVeil(stance, tint: .white.withAlphaComponent(0.16))
            fresh.frame = bounds
            fresh.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            insertSubview(fresh, aboveSubview: ground)
            veil = fresh
        }
        contents.forEach { $0.alpha = 0 }
        patience?.cancel()
        patience = Task { [weak self] in
            try? await Task.sleep(for: Self.patience)
            guard !Task.isCancelled else { return }
            self?.reveal(animated: true)
        }
    }

    /// Reveals the card once nothing of it is missing.
    private func settle(animated: Bool = true) {
        guard veil != nil, isComplete, cover.hasCome else { return }
        reveal(animated: animated)
    }

    private func reveal(animated: Bool) {
        patience?.cancel()
        patience = nil
        guard let veil else { return }
        self.veil = nil
        layoutIfNeeded()
        UIView.animate(withDuration: animated && window != nil ? 0.45 : 0, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
            self.contents.filter { $0 !== veil }.forEach { $0.alpha = 1 }
            veil.alpha = 0
        } completion: { _ in
            veil.removeFromSuperview()
        }
        onReveal?()
    }

    /// Has a story or a fact that comes later pass over what stood in its place.
    private func fadeNews(_ words: DiscoverTodayWords) {
        guard window != nil, storyLabel.text != words.story || facts != [words.facts, words.length] else { return }
        for label in [storyLabel, factsLabel] as [UILabel] {
            let fade = CATransition()
            fade.duration = 0.3
            label.layer.add(fade, forKey: "news")
        }
    }

    override func layoutSubviews() {
        shareTheRoom()
        super.layoutSubviews()
        let sizes = [bounds.width, bounds.height, reasonLabel.font.pointSize]
        guard fitted != sizes else { return }
        fitted = sizes
        fitName()
        if let glance { fitFacts(in: glance) } else { fitFacts() }
        fitReason()
        fitCritics()
    }

    /// Parts the room beside the cover between the words and what goes on from them. The words have all of it while the
    /// album has neither a story nor a second critic.
    private func shareTheRoom() {
        guard let widths else { return }
        let shares = Self.shares(bounds.width, cover: stance.cover, hasMore: !storyLabel.isHidden || critics.count > 1)
        widths.words.constant = max(shares.words.width, 0)
        widths.aside.constant = shares.aside?.width ?? 0
    }

    /// Gives the critics beside the words the lines the story leaves free, and none where only one would fit.
    private func fitCritics() {
        guard let widths else { return }
        let told = storyLabel.isHidden ? 0 : storyLabel.sizeThatFits(CGSize(width: widths.aside.constant, height: .greatestFiniteMagnitude)).height + Self.gapUnderStory
        let lines = Int((bounds.height - 2 * Self.pad - told) / DiscoverVerdictsView.lineHeight)
        verdicts.show(critics, most: lines < 2 ? 0 : lines)
    }

    /// Keeps a name on one line where a low card has room for one, a little smaller if need be.
    private func fitName() {
        guard stance.isLow, let name = titleLabel.text else { return }
        titleLabel.numberOfLines = Self.standsOnOneLine(name, in: bounds.size, titleLabel.font) ? 1 : 2
    }

    /// Says why in fewer words where the sentence would end in dots.
    private func fitReason() {
        reasonIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(beside: reasonLabel.font)
        reasonLabel.text = reasons.whole
        reasonLabel.superview?.superview?.layoutIfNeeded()
        let font = reasonLabel.font.withSize(reasonLabel.font.pointSize * Self.smallest)
        let room = CGSize(width: reasonLabel.bounds.width, height: .greatestFiniteMagnitude)
        let needed = (reasons.whole as NSString).boundingRect(with: room, options: .usesLineFragmentOrigin, attributes: [.font: font], context: nil)
        if needed.height > reasonLabel.bounds.height + 1 { reasonLabel.text = reasons.short }
    }

    /// Leaves the last fact of a line out where a card that lies has no room for it beside the score, once the number of
    /// reviews beside that has given way.
    private func fitFacts() {
        guard let row = factsLabel.superview, let font = factsLabel.font else { return }
        row.superview?.layoutIfNeeded()
        let width = { (line: ArraySlice<String>) in (line.joinedByDots() as NSString).size(withAttributes: [.font: font]).width.rounded(.up) }
        let taken = score.fit(in: row.bounds.width - Self.besideScore - (facts.map { width($0[...]) }.max() ?? 0))
        let room = row.bounds.width - (taken > 0 ? taken + Self.besideScore : 0)
        factsLabel.preferredMaxLayoutWidth = room
        let lines = facts.map { line in
            var line = line[...]
            while line.count > 1, width(line) > room { line.removeLast() }
            return line.joinedByDots()
        }
        factsLabel.text = lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Leaves as many facts beside a standing cover as have a line of their own under the critics. At a large text size the
    /// one before the last would end in dots for a last one nobody sees.
    private func fitFacts(in glance: UIStackView) {
        glance.layoutIfNeeded()
        let room = glance.bounds.height - verdicts.frame.maxY - Self.gapUnderVerdicts
        let lines = max(0, Int(room / factsLabel.font.lineHeight))
        let fitting = facts.joined().prefix(lines).joined(separator: "\n")
        if factsLabel.text != fitting { factsLabel.text = fitting }
    }
}

extension DiscoverTodayView {

    /// A part of the card as a block: where it is, read from the left, and how round.
    struct Part {
        let frame: CGRect
        let radius: CGFloat
    }

    /// Where a card of this stance and size has its cover, its words and its buttons.
    static func outline(_ stance: Stance, in size: CGSize, traits: UITraitCollection) -> [Part] {
        let fonts = Fonts(isLarge: stance.isLarge, traits: traits)
        let stands = !stance.lies
        let coverTop = stands ? pad + fonts.eyebrow.lineHeight + gapUnderEyebrow : (size.height - stance.cover) / 2
        var parts = [Part(frame: CGRect(x: pad, y: coverTop, width: stance.cover, height: stance.cover), radius: 12)]
        let start = stands ? pad : stance.fold?.upperBound ?? pad + stance.cover + besideCover
        let room = max(size.width - pad - start, 0) * (stance.hasAside ? 0.6 : 1)
        func line(_ font: UIFont, at y: CGFloat, _ share: CGFloat, from x: CGFloat, of width: CGFloat) {
            let height = (font.lineHeight * 0.66).rounded()
            parts.append(Part(frame: CGRect(x: x, y: y + (font.lineHeight - height) / 2, width: width * share, height: height), radius: min(height / 2, 7)))
        }
        line(fonts.eyebrow, at: pad, stands ? 0.36 : 0.3, from: start, of: room)
        if stands {
            let beside = pad + stance.cover + pad
            let width = max(size.width - pad - beside, 0)
            parts.append(Part(frame: CGRect(x: beside, y: coverTop, width: min(width, 64), height: 44), radius: 10))
            for (place, share) in [0.8, 0.55].enumerated() {
                line(fonts.reason, at: coverTop + stance.cover - CGFloat(2 - place) * fonts.reason.lineHeight, share, from: beside, of: width)
            }
        }
        var y = stands ? coverTop + stance.cover + gapUnderCover : pad + fonts.eyebrow.lineHeight + gapWhereItLies
        line(fonts.title, at: y, 0.72, from: start, of: room)
        y += fonts.title.lineHeight + gapUnderTitle
        line(fonts.artist, at: y, 0.44, from: start, of: room)
        y += fonts.artist.lineHeight + 2 * gapWhereItLies
        let foot = size.height - pad - DiscoverActionRow.height
        for share in [0.96, 0.9, 0.62] where y + fonts.story.lineHeight <= foot - gapOverButtons {
            line(fonts.story, at: y, share, from: start, of: room)
            y += fonts.story.lineHeight
        }
        let half = DiscoverActionRow.height / 2
        parts.append(Part(frame: CGRect(x: start, y: foot, width: min(150, room * 0.6), height: DiscoverActionRow.height), radius: half))
        parts.append(Part(frame: CGRect(x: start + min(150, room * 0.6) + 10, y: foot, width: DiscoverActionRow.height, height: DiscoverActionRow.height), radius: half))
        return parts
    }
}

extension UIImage.SymbolConfiguration {

    /// As large as the words in `font` beside it. Made from the font itself, a symbol grows with the text size a second time.
    convenience init(beside font: UIFont) {
        self.init(pointSize: font.pointSize, weight: .semibold, scale: .small)
    }
}

/// How a story begins, in as many lines as there is room for. Cut after the first it says nothing, so it is not shown.
private final class DiscoverStoryLabel: UILabel {

    static let fewestLines: CGFloat = 2

    init() {
        super.init(frame: .zero)
        numberOfLines = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var text: String? {
        didSet { setNeedsLayout() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        alpha = breaksOffAtOnce ? 0 : 1
    }

    private var breaksOffAtOnce: Bool {
        guard bounds.height < Self.fewestLines * font.lineHeight - 1 else { return false }
        return sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude)).height > bounds.height + 1
    }
}
