import FlaccyCore
import MidgarUI
import UIKit

/// Today's album: what it is, why it was picked for this person, what the critics gave it and how its story begins, over
/// its own cover in a blur. It stands on a phone, lies beside its cover where there is room, its story in a column of its
/// own across a wide page, and fills its part of a stage.
final class DiscoverTodayView: UIView {

    struct Stance: Hashable {
        /// Whether the words stand beside the cover and not under it.
        let lies: Bool
        let isLarge: Bool
        let cover: CGFloat
        /// Whether its story and the critics stand beside the words and not under them.
        let hasAside: Bool

        /// The stance that uses `size` best. On a stage nearly as tall as it is wide the album stands, so the cover and the
        /// critics share the top and the words have the whole width.
        init(in size: CGSize, on front: Discover.Front) {
            let room = size.height - 2 * DiscoverTodayView.pad
            isLarge = front.hasStage
            lies = isLarge ? size.width >= size.height * 1.35 : front.lies
            cover = lies ? min(room, size.width * (isLarge ? 0.55 : 0.5)) : isLarge ? min(size.height * 0.5, size.width * 0.52) : DiscoverTodayView.standingCover(in: size.width)
            hasAside = lies && !isLarge && DiscoverTodayView.shares(size.width, cover: cover, hasMore: true).aside != nil
        }
    }

    private struct Fonts {
        let eyebrow: UIFont
        let title: UIFont
        let artist: UIFont
        let reason: UIFont
        let story: UIFont

        init(isLarge: Bool, traits: UITraitCollection? = nil) {
            eyebrow = .scaled(.caption1, size: 12, weight: .bold, maxSize: 17, for: traits)
            title = .scaled(.title1, size: isLarge ? 34 : 25, weight: .bold, maxSize: isLarge ? 46 : 36, for: traits)
            artist = .scaled(.headline, size: isLarge ? 20 : 17, weight: .medium, maxSize: isLarge ? 28 : 25, for: traits)
            reason = .scaled(.subheadline, size: isLarge ? 15 : 14, weight: .semibold, maxSize: 21, for: traits)
            story = .scaled(.body, size: isLarge ? 16 : 15, weight: .regular, maxSize: 23, for: traits)
        }
    }

    fileprivate static let pad: CGFloat = 18
    private static let radius: CGFloat = 24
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
    /// What is between two parts of the words of a small card that lies.
    private static let gapWhereItLies: CGFloat = 8
    private static let gapUnderTitle: CGFloat = 2
    private static let gapUnderStory: CGFloat = 14
    private static let storyLines: CGFloat = 3
    /// How far a name and a reason may shrink to stay whole.
    private static let smallest: CGFloat = 0.8
    /// The narrowest cover with room for the critics' names beside it.
    private static let leastForVerdicts: CGFloat = 200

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
    private var facts: [String] = []
    /// Why it was picked, in a sentence and in fewer words.
    private var reasons = (whole: "", short: "")
    /// The card's size and that of its text when the words were last fitted.
    private var fitted: [CGFloat] = []
    private var shown: String?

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
        }
        accessibilityElements = [face, actions]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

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

    /// How tall a card `width` wide is where it lies without a stage: as its words ask for, a name on two lines where its
    /// story stands beside them and `lines` of that story under them where it does not.
    static func lyingHeight(width: CGFloat, lines: Int, traits: UITraitCollection) -> CGFloat {
        let fonts = Fonts(isLarge: false, traits: traits)
        let words = fonts.eyebrow.lineHeight + fonts.title.lineHeight + fonts.artist.lineHeight + fonts.reason.lineHeight + DiscoverScoreView.height(traits)
        let gaps = 4 * gapWhereItLies + gapUnderTitle + gapOverButtons + slack
        let bare = 2 * pad + words + gaps + DiscoverActionRow.height
        let tall = max(bare + fonts.title.lineHeight, lying).rounded(.up)
        guard shares(width, cover: min(tall - 2 * pad, width / 2), hasMore: true).aside == nil else { return tall }
        return max(bare + CGFloat(lines) * fonts.story.lineHeight, lying).rounded(.up)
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
        if stance.lies { arrangeLying() } else { arrangeStanding() }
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

    /// The cover and beside it what is known of the album at a glance; the words under both.
    private func arrangeStanding() {
        let top = column([eyebrow])
        let glance = column([score, verdicts, UIView(), factsLabel])
        glance.setCustomSpacing(Self.gapUnderScore, after: score)
        glance.setCustomSpacing(Self.gapUnderVerdicts, after: verdicts)
        self.glance = glance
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
            glance.leadingAnchor.constraint(equalTo: cover.trailingAnchor, constant: Self.pad),
            glance.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.pad),
            glance.topAnchor.constraint(equalTo: cover.topAnchor),
            glance.bottomAnchor.constraint(equalTo: cover.bottomAnchor),
            words.topAnchor.constraint(equalTo: cover.bottomAnchor, constant: Self.gapUnderCover),
            words.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.pad),
            words.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.pad),
            words.bottomAnchor.constraint(equalTo: actions.topAnchor, constant: -Self.gapOverButtons),
            actions.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.pad),
        ])
    }

    private func arrangeLying() {
        let reason = reasonRow
        let glance = UIStackView(arrangedSubviews: [score, factsLabel, UIView()])
        glance.spacing = 18
        glance.alignment = .center
        let words = column([eyebrow, titleLabel, artistLabel, reason, glance] + (stance.hasAside ? [] : [storyLabel]) + [UIView()])
        words.setCustomSpacing(Self.gapWhereItLies, after: eyebrow)
        words.setCustomSpacing(Self.gapUnderTitle, after: titleLabel)
        words.setCustomSpacing(Self.gapWhereItLies, after: artistLabel)
        words.setCustomSpacing(stance.isLarge ? 14 : Self.gapWhereItLies, after: reason)
        words.setCustomSpacing(stance.isLarge ? 14 : Self.gapWhereItLies, after: glance)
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

    func show(_ words: DiscoverTodayWords, of album: Discover.Album) {
        ground.show(album.colour, isAnother: album.id != shown)
        shown = album.id
        cover.show(album, side: stance.cover)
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
            verdicts.show(critics, most: stance.cover < Self.leastForVerdicts ? 0 : Int((stance.cover - 150) / DiscoverVerdictsView.lineHeight))
        }
        facts = words.facts + words.length
        factsLabel.text = stance.lies ? words.twoLines : facts.joined(separator: "\n")
        fitted = []
        setNeedsLayout()
        actions.show(words.place, canPreview: words.canPreview, isPreviewing: words.isPreviewing)
        face.accessibilityLabel = words.spoken
        accessibilityElements = [face] + actions.buttons
    }

    override func layoutSubviews() {
        shareTheRoom()
        super.layoutSubviews()
        let sizes = [bounds.width, bounds.height, reasonLabel.font.pointSize]
        guard fitted != sizes else { return }
        fitted = sizes
        fitFacts()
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

    /// Leaves as many facts beside a standing cover as have a line of their own under the critics. At a large text size the
    /// one before the last would end in dots for a last one nobody sees.
    private func fitFacts() {
        guard let glance else { return }
        glance.layoutIfNeeded()
        let room = glance.bounds.height - verdicts.frame.maxY - Self.gapUnderVerdicts
        let lines = max(0, Int(room / factsLabel.font.lineHeight))
        let fitting = facts.prefix(lines).joined(separator: "\n")
        if factsLabel.text != fitting { factsLabel.text = fitting }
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

/// The critics' score with a star, and how many reviews it stands on.
final class DiscoverScoreView: UIStackView {

    private let numberLabel = UILabel()
    private let reviewsLabel = UILabel()

    private static func numberFont(_ traits: UITraitCollection? = nil) -> UIFont {
        UIFontMetrics(forTextStyle: .title1).scaledFont(for: .monospacedDigitSystemFont(ofSize: 34, weight: .bold), maximumPointSize: 46, compatibleWith: traits)
    }

    private static func reviewsFont(_ traits: UITraitCollection? = nil) -> UIFont {
        .scaled(.footnote, size: 13, weight: .medium, maxSize: 19, for: traits)
    }

    /// How tall it is with a line for the number of reviews under the score.
    static func height(_ traits: UITraitCollection) -> CGFloat {
        numberFont(traits).lineHeight + reviewsFont(traits).lineHeight
    }

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = 0
        alignment = .leading
        numberLabel.font = Self.numberFont()
        reviewsLabel.font = Self.reviewsFont()
        reviewsLabel.textColor = .flaccySecondaryLabel
        reviewsLabel.adjustsFontSizeToFitWidth = true
        reviewsLabel.minimumScaleFactor = 0.6
        for label in [numberLabel, reviewsLabel] {
            label.adjustsFontForContentSizeCategory = true
            label.setContentCompressionResistancePriority(.almostRequired, for: .horizontal)
            addArrangedSubview(label)
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func show(_ score: Int, reviews: String) {
        isHidden = score == 0
        let side = numberLabel.font.capHeight * 0.92
        let star = NSTextAttachment(image: UIImage(systemName: "star.fill")?.withTintColor(.systemYellow, renderingMode: .alwaysOriginal) ?? UIImage())
        star.bounds = CGRect(x: 0, y: (numberLabel.font.capHeight - side) / 2, width: side * 1.06, height: side)
        let text = NSMutableAttributedString(attachment: star)
        text.append(NSAttributedString(string: "\u{2009}\(score.formatted())"))
        numberLabel.attributedText = text
        reviewsLabel.text = reviews
        reviewsLabel.isHidden = reviews.isEmpty
    }
}

/// What the publications gave an album, one to a line.
final class DiscoverVerdictsView: UIStackView {

    static let lineHeight: CGFloat = 23
    private var shown: [DiscoverTodayWords.Verdict] = []

    init() {
        super.init(frame: .zero)
        axis = .vertical
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func show(_ verdicts: [DiscoverTodayWords.Verdict], most: Int) {
        let verdicts = Array(verdicts.prefix(max(most, 0)))
        guard verdicts != shown else { return }
        shown = verdicts
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        for verdict in verdicts { addArrangedSubview(line(verdict)) }
    }

    private func line(_ verdict: DiscoverTodayWords.Verdict) -> UIView {
        let (by, said) = (UILabel(), UILabel())
        by.text = verdict.by
        by.font = .scaled(.footnote, size: 13, weight: .regular, maxSize: 17)
        by.textColor = .flaccySecondaryLabel
        said.text = verdict.said
        said.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedDigitSystemFont(ofSize: 13, weight: .semibold), maximumPointSize: 17)
        said.textColor = .flaccyLabel
        said.setContentHuggingPriority(.required, for: .horizontal)
        said.setContentCompressionResistancePriority(.required, for: .horizontal)
        let line = UIStackView(arrangedSubviews: [by, said])
        line.spacing = 8
        line.heightAnchor.constraint(equalToConstant: Self.lineHeight).isActive = true
        return line
    }
}
