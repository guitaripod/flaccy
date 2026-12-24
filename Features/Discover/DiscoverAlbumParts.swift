import FlaccyCore
import MidgarUI
import UIKit

/// A part of an album's page: its name over what it holds. One with nothing in it hides.
class DiscoverPart: UIStackView {

    let section: Discover.Section
    let heading = UILabel()
    /// Whether the part has a column to itself, where nothing needs folding away.
    var isRoomy = false
    /// How many columns its lines stand in: two on a page wide enough for both.
    var lanes = 1
    /// How far a row that scrolls sideways reaches past the part, to the edges of the page.
    var bleed: CGFloat = 0

    init(_ section: Discover.Section) {
        self.section = section
        super.init(frame: .zero)
        axis = .vertical
        spacing = 10
        isHidden = true
        heading.font = .scaled(.title2, size: 22, weight: .bold, maxSize: 32)
        heading.adjustsFontForContentSizeCategory = true
        heading.textColor = .white
        heading.numberOfLines = 0
        heading.accessibilityTraits = .header
        addArrangedSubview(heading)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    /// Shows what the page knows of it by now.
    func show(_ model: DiscoverAlbumModel) {
        heading.text = DiscoverCopy.title(of: section, for: model.album, artist: model.artist?.name)
    }

    static func label(_ text: String, size: CGFloat, weight: UIFont.Weight = .regular, strength: CGFloat = 1, style: UIFont.TextStyle = .body) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .scaled(style, size: size, weight: weight, maxSize: size * 1.6)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white.withAlphaComponent(strength)
        label.numberOfLines = 0
        return label
    }

    static func button(_ title: String) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.baseForegroundColor = .white
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 0, bottom: 10, trailing: 0)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFont.scaled(.subheadline, size: 15, weight: .semibold, maxSize: 23)
            return attributes
        }
        let button = UIButton(configuration: configuration)
        button.contentHorizontalAlignment = .leading
        return button
    }

    func clear(but kept: [UIView] = []) {
        for view in arrangedSubviews where view !== heading && !kept.contains(where: { $0 === view }) { view.removeFromSuperview() }
    }
}

/// Lines in one column, or in two that read down the first and then the second.
final class DiscoverLanes: UIStackView {

    private let gap: CGFloat

    /// `gap` is what is between two lines.
    init(gap: CGFloat) {
        self.gap = gap
        super.init(frame: .zero)
        alignment = .top
        distribution = .fillEqually
        spacing = 36
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    /// Lays `lines` out. A line that names those under it never ends a column, and stands a little apart from those above.
    func fill(_ lines: [UIView], lanes: Int, isGroup: (Int) -> Bool = { _ in false }) {
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        var half = lanes > 1 ? (lines.count + 1) / 2 : lines.count
        if half < lines.count, half > 0, isGroup(half - 1) { half -= 1 }
        for range in [0..<half, half..<lines.count] where lanes > 1 || !range.isEmpty {
            let lane = UIStackView(arrangedSubviews: Array(lines[range]))
            lane.axis = .vertical
            lane.spacing = gap
            for place in range.dropFirst() where isGroup(place) { lane.setCustomSpacing(18, after: lines[place - 1]) }
            addArrangedSubview(lane)
        }
    }
}

/// "214 plays · 6 of 9 albums in your library".
final class DiscoverYouPart: DiscoverPart {

    private let line = DiscoverPart.label("", size: 16, strength: 0.8)

    init() {
        super.init(.you)
        addArrangedSubview(line)
    }

    override func show(_ model: DiscoverAlbumModel) {
        super.show(model)
        guard let artist = model.artist, artist.standing.plays > 0 || artist.owned > 0 else { return isHidden = true }
        isHidden = false
        line.text = DiscoverCopy.history(artist.standing, owned: artist.owned, of: artist.of)
    }
}

/// What every publication gave the album, each with the length of its score, and the way to its review.
final class DiscoverCriticsPart: DiscoverPart {

    private static let fewest = 6
    private let rows = DiscoverLanes(gap: 0)
    private let more = DiscoverPart.button("")
    private var isOpen = false
    private var shown: (critics: Discover.Critics, all: Bool, lanes: Int)?

    init() {
        super.init(.critics)
        addArrangedSubview(rows)
        addArrangedSubview(more)
        more.addAction(UIAction { [weak self] _ in self?.unfold() }, for: .touchUpInside)
    }

    private func unfold() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        isOpen.toggle()
        shown.map { fill($0.critics) }
    }

    override func show(_ model: DiscoverAlbumModel) {
        super.show(model)
        guard let critics = model.details?.critics, !critics.reviews.isEmpty else { return isHidden = true }
        isHidden = false
        if shown?.critics != critics || shown?.all != (isRoomy || isOpen) || shown?.lanes != lanes { fill(critics) }
    }

    private func fill(_ critics: Discover.Critics) {
        let all = isRoomy || isOpen
        let fewest = Self.fewest * lanes
        shown = (critics, all, lanes)
        rows.fill(critics.reviews.prefix(all ? critics.reviews.count : fewest).map(DiscoverReviewRow.init), lanes: lanes)
        more.isHidden = isRoomy || critics.reviews.count <= fewest
        more.configuration?.title = isOpen ? String(localized: "Show Less") : String(localized: "Show All")
    }
}

/// A publication's verdict over a line as long as its score. With an address it opens the review.
private final class DiscoverReviewRow: UIControl {

    private static let height: CGFloat = 44

    init(_ review: Discover.Review) {
        super.init(frame: .zero)
        let by = DiscoverPart.label(review.by, size: 15, strength: 0.9, style: .subheadline)
        by.numberOfLines = 1
        let verdict = DiscoverPart.label(review.verdict, size: 15, weight: .semibold, style: .subheadline)
        verdict.setContentHuggingPriority(.required, for: .horizontal)
        verdict.setContentCompressionResistancePriority(.required, for: .horizontal)
        let words = UIStackView(arrangedSubviews: [by, verdict])
        words.spacing = 10
        let bar = UIView()
        bar.backgroundColor = .white.withAlphaComponent(0.12)
        bar.layer.cornerRadius = 1.5
        let fill = UIView()
        fill.backgroundColor = .white.withAlphaComponent(0.7)
        fill.layer.cornerRadius = 1.5
        fill.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(fill)
        bar.isHidden = review.score == nil
        let column = UIStackView(arrangedSubviews: [words, bar])
        column.axis = .vertical
        column.spacing = 6
        column.isUserInteractionEnabled = false
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: Self.height),
            column.centerYAnchor.constraint(equalTo: centerYAnchor), column.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 7),
            column.leadingAnchor.constraint(equalTo: leadingAnchor), column.trailingAnchor.constraint(equalTo: trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 3),
            fill.topAnchor.constraint(equalTo: bar.topAnchor), fill.bottomAnchor.constraint(equalTo: bar.bottomAnchor), fill.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            fill.widthAnchor.constraint(equalTo: bar.widthAnchor, multiplier: CGFloat(min(max(review.score ?? 0, 1), 100)) / 100),
        ])
        isAccessibilityElement = true
        accessibilityLabel = "\(review.by), \(review.verdict)"
        guard let url = URL(string: review.url), !review.url.isEmpty else { return }
        accessibilityTraits = .link
        highlightsUnderPointer(cornerRadius: 8)
        addAction(UIAction { _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            UIApplication.shared.open(url)
        }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { midgarShowsPress(isHighlighted) }
    }
}

/// The album's story in its article's words, folded on a narrow page.
final class DiscoverStoryPart: DiscoverPart {

    private let opening = DiscoverPart.label("", size: 17, strength: 0.88)
    private let parts = UIStackView()
    private let more = DiscoverPart.button("")
    private let source = DiscoverPart.button("")
    private var isOpen = false
    private var url: URL?
    private var shown: [Discover.StoryPart] = []

    init() {
        super.init(.story)
        parts.axis = .vertical
        parts.spacing = 8
        for view in [opening, parts, more, source] { addArrangedSubview(view) }
        setCustomSpacing(0, after: more)
        more.addAction(UIAction { [weak self] _ in self?.unfold() }, for: .touchUpInside)
        source.configuration?.title = String(localized: "Read on Wikipedia")
        source.configuration?.image = UIImage(systemName: "arrow.up.forward", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        source.configuration?.imagePlacement = .trailing
        source.configuration?.imagePadding = 5
        source.addAction(UIAction { [weak self] _ in self?.openSource() }, for: .touchUpInside)
    }

    private func unfold() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        isOpen.toggle()
        fold()
    }

    private func openSource() {
        guard let url else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        UIApplication.shared.open(url)
    }

    override func show(_ model: DiscoverAlbumModel) {
        super.show(model)
        guard let story = model.story, !story.text.isEmpty else { return isHidden = true }
        isHidden = false
        opening.text = story.text
        url = story.url
        source.isHidden = story.url == nil
        let fresh = model.details?.story ?? []
        if fresh != shown {
            shown = fresh
            parts.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for part in fresh {
                let name = DiscoverPart.label(DiscoverCopy.part(part.kind), size: 17, weight: .bold, style: .headline)
                name.accessibilityTraits = .header
                let text = DiscoverPart.label(part.text, size: 16, strength: 0.76)
                parts.addArrangedSubview(name)
                parts.addArrangedSubview(text)
                parts.setCustomSpacing(18, after: text)
            }
        }
        fold()
    }

    private func fold() {
        let all = isRoomy || isOpen
        opening.numberOfLines = all ? 0 : 6
        parts.isHidden = !all || shown.isEmpty
        more.isHidden = isRoomy || (shown.isEmpty && (opening.text?.count ?? 0) < 260)
        more.configuration?.title = isOpen ? String(localized: "Show Less") : String(localized: "Read More")
    }
}

/// Lines of a name and what goes with it: who played what, where it charted, its honours and its details.
final class DiscoverListPart: DiscoverPart {

    private static let fewest = 8
    private let rows = DiscoverLanes(gap: 9)
    private let more = DiscoverPart.button("")
    private var isOpen = false
    private var shown: (lines: [DiscoverAlbumLines.Line], all: Bool, lanes: Int)?
    private let read: (DiscoverAlbumModel) -> [DiscoverAlbumLines.Line]
    var onArtist: ((String) -> Void)?

    init(_ section: Discover.Section, read: @escaping (DiscoverAlbumModel) -> [DiscoverAlbumLines.Line]) {
        self.read = read
        super.init(section)
        addArrangedSubview(rows)
        addArrangedSubview(more)
        more.addAction(UIAction { [weak self] _ in self?.unfold() }, for: .touchUpInside)
    }

    private func unfold() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        isOpen.toggle()
        shown.map { fill($0.lines) }
    }

    override func show(_ model: DiscoverAlbumModel) {
        super.show(model)
        let lines = read(model)
        isHidden = lines.isEmpty
        if shown?.lines != lines || shown?.all != (isRoomy || isOpen) || shown?.lanes != lanes { fill(lines) }
    }

    private func fill(_ lines: [DiscoverAlbumLines.Line]) {
        let all = isRoomy || isOpen
        let fewest = Self.fewest * lanes
        shown = (lines, all, lanes)
        rows.fill(lines.prefix(all ? lines.count : fewest).map(row), lanes: lanes) { lines[$0].isGroup }
        more.isHidden = isRoomy || lines.count <= fewest
        more.configuration?.title = isOpen ? String(localized: "Show Less") : String(localized: "Show All")
    }

    private func row(_ line: DiscoverAlbumLines.Line) -> UIView {
        if line.isGroup {
            let name = DiscoverPart.label(line.name, size: 13, weight: .semibold, strength: 0.6, style: .footnote)
            name.accessibilityTraits = .header
            return name
        }
        let name = DiscoverPart.label(line.name, size: 15, weight: .medium, strength: 0.95, style: .subheadline)
        let value = DiscoverPart.label(line.value, size: 15, strength: 0.66, style: .subheadline)
        value.textAlignment = .natural
        let row = UIStackView(arrangedSubviews: [name, value])
        row.alignment = .firstBaseline
        row.distribution = .fill
        row.spacing = 12
        name.widthAnchor.constraint(equalTo: row.widthAnchor, multiplier: 0.42).isActive = true
        row.isAccessibilityElement = true
        row.accessibilityLabel = "\(line.name), \(line.value)"
        guard let artist = line.artist else { return row }
        row.accessibilityTraits = .button
        row.addGestureRecognizer(PressRecognizer { [weak self] in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.onArtist?(artist)
        })
        row.highlightsUnderPointer(cornerRadius: 6)
        return row
    }
}

/// A tap that calls what it was made with.
private final class PressRecognizer: UITapGestureRecognizer {

    private let work: () -> Void

    init(_ work: @escaping () -> Void) {
        self.work = work
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(press))
    }

    @objc private func press() { work() }
}

/// A shelf on an album's page: the artist's other albums, or what is heard with it.
final class DiscoverShelfPart: DiscoverPart {

    private let shelf = DiscoverShelfView()
    private var height: NSLayoutConstraint!
    private var sides: (leading: NSLayoutConstraint, trailing: NSLayoutConstraint)!
    private let read: (DiscoverAlbumModel) -> (albums: [Int], wall: DiscoverWall?)

    init(_ section: Discover.Section, read: @escaping (DiscoverAlbumModel) -> (albums: [Int], wall: DiscoverWall?)) {
        self.read = read
        super.init(section)
        heading.isHidden = true
        shelf.clipsToBounds = true
        shelf.translatesAutoresizingMaskIntoConstraints = false
        let place = UIView()
        place.addSubview(shelf)
        addArrangedSubview(place)
        height = shelf.heightAnchor.constraint(equalToConstant: 0)
        sides = (shelf.leadingAnchor.constraint(equalTo: place.leadingAnchor), shelf.trailingAnchor.constraint(equalTo: place.trailingAnchor))
        NSLayoutConstraint.activate([
            height, sides.leading, sides.trailing, shelf.topAnchor.constraint(equalTo: place.topAnchor), shelf.bottomAnchor.constraint(equalTo: place.bottomAnchor),
        ])
    }

    weak var delegate: DiscoverShelfDelegate? {
        didSet { shelf.delegate = delegate }
    }

    override func show(_ model: DiscoverAlbumModel) {
        super.show(model)
        let found = read(model)
        guard let world = model.world, !found.albums.isEmpty else { return isHidden = true }
        isHidden = false
        let cover: CGFloat = 148
        let size = DiscoverShelfView.Size(cover: cover, card: DiscoverCardView.height(side: cover, traits: traitCollection), header: DiscoverShelfHeader.height(traitCollection), leading: bleed, trailing: bleed)
        height.constant = size.height
        sides.leading.constant = -bleed
        sides.trailing.constant = bleed
        shelf.show(DiscoverShelfView.Content(
            title: heading.text ?? "", subtitle: DiscoverCopy.albums(found.albums.count), cards: found.albums.prefix(Discover.Page.onShelf).map { Discover.Card(album: $0) },
            doors: [], kind: nil, wall: found.wall, world: world, person: model.person, day: model.day, size: size
        ))
    }
}
