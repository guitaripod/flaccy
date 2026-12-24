import FlaccyCore
import MidgarUI
import UIKit

/// Today's album: what it is, why it was picked for this person, what the critics gave it and how its story begins, over
/// its own cover in a blur. It stands on a phone, lies beside its cover where there is room, and fills its part of a stage.
final class DiscoverTodayView: UIView {

    struct Stance: Hashable {
        /// Whether the words stand beside the cover and not under it.
        let lies: Bool
        let isLarge: Bool
        let cover: CGFloat

        /// The stance that uses `size` best. On a stage nearly as tall as it is wide the album stands, so the cover and the
        /// critics share the top and the words have the whole width.
        init(in size: CGSize, on front: Discover.Front) {
            let room = size.height - 2 * DiscoverTodayView.pad
            isLarge = front.hasStage
            lies = isLarge ? size.width >= size.height * 1.35 : front.lies
            cover = lies ? min(room, size.width * (isLarge ? 0.55 : 0.5)) : isLarge ? min(size.height * 0.5, size.width * 0.52) : DiscoverTodayView.standingCover(in: size.width)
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
    private static let gapUnderEyebrow: CGFloat = 10
    private static let gapUnderCover: CGFloat = 14
    private static let gapOverButtons: CGFloat = 14
    private static let storyLines: CGFloat = 3
    /// The narrowest cover with room for the critics' names beside it.
    private static let leastForVerdicts: CGFloat = 200

    let stance: Stance
    private let backdrop = UIImageView()
    private let shade = CAGradientLayer()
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
    private let storyLabel = UILabel()
    private let actions = DiscoverActionRow()
    private var blurring: Task<Void, Never>?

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
        dressBackdrop()
        dressLabels()
        arrange()
        face.lifted = self
        face.onHold = { [weak self] isHeld in self?.midgarShowsPress(isHeld) }
        face.addAction(UIAction { [weak self] _ in self?.onOpen?() }, for: .touchUpInside)
        cover.onPicture = { [weak self] picture in
            self?.blur(picture)
            self?.onPicture?(picture)
        }
        accessibilityElements = [face, actions]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit { blurring?.cancel() }

    var zoomCover: UIView? { cover.zoomCover }

    /// How wide the cover of a card that stands on a phone is, `width` being the card's own.
    fileprivate static func standingCover(in width: CGFloat) -> CGFloat {
        min(max(width * 0.48, 140), 230).rounded()
    }

    /// How tall a card `width` wide is where it stands: its cover, a name on two lines and three lines of its story.
    static func standingHeight(width: CGFloat, traits: UITraitCollection) -> CGFloat {
        let fonts = Fonts(isLarge: false, traits: traits)
        let words = fonts.eyebrow.lineHeight + 2 * fonts.title.lineHeight + fonts.artist.lineHeight + fonts.reason.lineHeight + storyLines * fonts.story.lineHeight
        let gaps = gapUnderEyebrow + gapUnderCover + 2 + 8 + 8 + gapOverButtons
        return (2 * pad + standingCover(in: width) + words + gaps + DiscoverActionRow.height).rounded(.up)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shade.frame = bounds
        CATransaction.commit()
    }

    private func dressBackdrop() {
        backdrop.contentMode = .scaleAspectFill
        shade.colors = [UIColor.black.withAlphaComponent(0.3).cgColor, UIColor.black.withAlphaComponent(0.62).cgColor]
        backdrop.layer.addSublayer(shade)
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
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.8
        factsLabel.numberOfLines = 0
        storyLabel.numberOfLines = 0
        storyLabel.setContentCompressionResistancePriority(.fittingSizeLevel, for: .vertical)
        storyLabel.setContentHuggingPriority(.defaultHigh, for: .vertical)
        reasonIcon.tintColor = .white
        reasonIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: fonts.reason, scale: .small)
        reasonIcon.setContentHuggingPriority(.required, for: .horizontal)
        reasonIcon.setContentCompressionResistancePriority(.required, for: .horizontal)
        for label in [titleLabel, artistLabel, reasonLabel] { label.setContentCompressionResistancePriority(.required, for: .vertical) }
    }

    private func arrange() {
        for view in [backdrop, cover, face, actions] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([backdrop, face].flatMap { view in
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
        let facts = column([score, verdicts, UIView(), factsLabel])
        facts.setCustomSpacing(14, after: score)
        facts.setCustomSpacing(8, after: verdicts)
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
            facts.leadingAnchor.constraint(equalTo: cover.trailingAnchor, constant: Self.pad),
            facts.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.pad),
            facts.topAnchor.constraint(equalTo: cover.topAnchor),
            facts.bottomAnchor.constraint(equalTo: cover.bottomAnchor),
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
        let words = column([eyebrow, titleLabel, artistLabel, reason, glance, storyLabel, UIView()])
        words.setCustomSpacing(8, after: eyebrow)
        words.setCustomSpacing(2, after: titleLabel)
        words.setCustomSpacing(8, after: artistLabel)
        words.setCustomSpacing(stance.isLarge ? 14 : 8, after: reason)
        words.setCustomSpacing(stance.isLarge ? 14 : 8, after: glance)
        NSLayoutConstraint.activate([
            cover.centerYAnchor.constraint(equalTo: centerYAnchor),
            words.topAnchor.constraint(equalTo: topAnchor, constant: Self.pad),
            words.leadingAnchor.constraint(equalTo: cover.trailingAnchor, constant: Self.pad + 4),
            words.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.pad),
            words.bottomAnchor.constraint(equalTo: actions.topAnchor, constant: -Self.gapOverButtons),
            actions.leadingAnchor.constraint(equalTo: words.leadingAnchor),
        ])
    }

    func show(_ words: DiscoverTodayWords, of album: Discover.Album) {
        backgroundColor = album.colour == 0 ? .darkGray : UIColor(cover: album.colour)
        cover.show(album, side: stance.cover)
        titleLabel.text = words.title
        artistLabel.text = words.artist
        reasonLabel.text = words.reason
        reasonIcon.image = UIImage(systemName: words.isTheirs ? "headphones" : "chart.line.uptrend.xyaxis")
        storyLabel.text = words.story
        score.show(words.score, reviews: words.reviews)
        verdicts.show(words.verdicts, most: stance.cover < Self.leastForVerdicts ? 0 : Int((stance.cover - 150) / DiscoverVerdictsView.lineHeight))
        factsLabel.text = [words.facts.replacingOccurrences(of: " \u{00B7} ", with: "\n"), words.length.replacingOccurrences(of: " \u{00B7} ", with: "\n")]
            .filter { !$0.isEmpty }.joined(separator: "\n")
        if stance.lies { factsLabel.text = [words.facts, words.length].filter { !$0.isEmpty }.joined(separator: "\n") }
        actions.show(words.place, canPreview: words.canPreview, isPreviewing: words.isPreviewing)
        face.accessibilityLabel = words.spoken
        accessibilityElements = [face] + actions.buttons
    }

    /// Lays the cover, blurred, behind the words. It is made once for a cover, away from the main thread.
    private func blur(_ picture: UIImage) {
        blurring?.cancel()
        blurring = Task { [weak self] in
            let wash = await Self.wash(picture)
            guard !Task.isCancelled, let self else { return }
            backdrop.fadeIn(wash)
        }
    }

    @concurrent
    nonisolated private static func wash(_ picture: UIImage) async -> UIImage? {
        CoverBlur.blurred(picture)
    }
}

/// The critics' score with a star, and how many reviews it stands on.
final class DiscoverScoreView: UIStackView {

    private let numberLabel = UILabel()
    private let reviewsLabel = UILabel()

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = 0
        alignment = .leading
        numberLabel.font = UIFontMetrics(forTextStyle: .title1).scaledFont(for: .monospacedDigitSystemFont(ofSize: 34, weight: .bold), maximumPointSize: 46)
        reviewsLabel.font = .scaled(.footnote, size: 13, weight: .medium, maxSize: 19)
        reviewsLabel.textColor = .flaccySecondaryLabel
        for label in [numberLabel, reviewsLabel] {
            label.adjustsFontForContentSizeCategory = true
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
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
