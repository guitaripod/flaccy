import FlaccyCore
import MidgarUI
import UIKit

/// One of the artist's songs: its place, the sleeve it is on, the title over the record, and the plays.
final class ArtistSongCell: UICollectionViewCell {

    private let rankLabel = UILabel()
    private let artworkView = UIImageView()
    private let titleLabel = UILabel()
    private let albumLabel = UILabel()
    private let playsLabel = UILabel()
    private var artworkKey: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.highlightsUnderPointer(cornerRadius: 12)
        rankLabel.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .monospacedDigitSystemFont(ofSize: 15, weight: .semibold), maximumPointSize: 24)
        rankLabel.adjustsFontForContentSizeCategory = true
        rankLabel.textColor = .white.withAlphaComponent(0.45)
        rankLabel.textAlignment = .center

        artworkView.contentMode = .scaleAspectFill
        artworkView.clipsToBounds = true
        artworkView.layer.cornerRadius = ThemeShape.coverRadius(6, side: 44)
        artworkView.layer.cornerCurve = .continuous
        artworkView.backgroundColor = .white.withAlphaComponent(0.08)

        titleLabel.font = .scaled(.body, size: 16, weight: .medium)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        albumLabel.font = .scaled(.footnote, size: 13, weight: .regular)
        albumLabel.adjustsFontForContentSizeCategory = true
        albumLabel.textColor = .white.withAlphaComponent(0.5)
        let words = UIStackView(arrangedSubviews: [titleLabel, albumLabel])
        words.axis = .vertical
        words.spacing = 2
        words.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        playsLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedDigitSystemFont(ofSize: 13, weight: .regular), maximumPointSize: 22)
        playsLabel.adjustsFontForContentSizeCategory = true
        playsLabel.textColor = .white.withAlphaComponent(0.45)
        playsLabel.setContentHuggingPriority(.required, for: .horizontal)
        playsLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [rankLabel, artworkView, words, playsLabel])
        row.spacing = 12
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            rankLabel.widthAnchor.constraint(equalToConstant: 22),
            artworkView.widthAnchor.constraint(equalToConstant: 44),
            artworkView.heightAnchor.constraint(equalToConstant: 44),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 7),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -7),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 4),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { contentView.midgarShowsPress(isHighlighted) }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        artworkKey = nil
        artworkView.image = nil
    }

    /// `sleeve` names the record the cover is cached under: the album's credit, which on a compilation is not the
    /// song's own artist.
    func configure(track: Track, rank: Int, plays: Int, sleeve: (title: String, artist: String)) {
        rankLabel.text = rank.formatted()
        titleLabel.text = track.title
        albumLabel.text = track.albumTitle
        playsLabel.text = plays > 0 ? ArtistPageCopy.plays(plays) : nil
        playsLabel.isHidden = plays <= 0
        accessibilityLabel = [track.title, track.albumTitle, playsLabel.text].compactMap { $0 }.joined(separator: ", ")
        let key = sleeve.title + "|" + sleeve.artist
        if let cached = AlbumArtworkCache.shared.thumbnail(forAlbum: sleeve.title, artist: sleeve.artist) {
            artworkKey = nil
            artworkView.image = cached
            return
        }
        artworkKey = key
        artworkView.image = nil
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: sleeve.title, artist: sleeve.artist) { [weak self] image in
            guard let self, self.artworkKey == key else { return }
            self.artworkView.image = image
        }
    }
}

/// Latest Release or Your Most Played: a cover beside an accent eyebrow, the title and a detail line.
final class ArtistFeatureCell: UICollectionViewCell, CoverZoomSource {

    var zoomCover: UIView? { coverView }

    private let coverView = UIImageView()
    private let eyebrowLabel = UILabel()
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private var artworkKey: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .white.withAlphaComponent(0.06)
        contentView.layer.cornerRadius = 18
        contentView.layer.cornerCurve = .continuous
        contentView.highlightsUnderPointer(cornerRadius: 18)

        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.layer.cornerRadius = ThemeShape.coverRadius(8, side: 96)
        coverView.layer.cornerCurve = .continuous
        coverView.backgroundColor = .white.withAlphaComponent(0.08)

        eyebrowLabel.font = .scaled(.caption1, size: 11, weight: .bold, maxSize: 18)
        eyebrowLabel.adjustsFontForContentSizeCategory = true
        titleLabel.font = .scaled(.headline, size: 18, weight: .bold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 2
        detailLabel.font = .scaled(.footnote, size: 13, weight: .regular)
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.textColor = .white.withAlphaComponent(0.55)
        detailLabel.numberOfLines = 2

        let words = UIStackView(arrangedSubviews: [eyebrowLabel, titleLabel, detailLabel])
        words.axis = .vertical
        words.spacing = 4
        let row = UIStackView(arrangedSubviews: [coverView, words])
        row.spacing = 14
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            coverView.widthAnchor.constraint(equalToConstant: 96),
            coverView.heightAnchor.constraint(equalToConstant: 96),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { contentView.midgarShowsPress(isHighlighted) }
    }

    func configure(album: Album, eyebrow: String, detail: String, accent: UIColor) {
        eyebrowLabel.attributedText = NSAttributedString(string: eyebrow.localizedUppercase, attributes: [.kern: 1.0, .foregroundColor: accent])
        titleLabel.text = album.title
        detailLabel.text = detail
        accessibilityLabel = "\(eyebrow): \(album.title), \(detail)"
        if let image = album.artwork ?? AlbumArtworkCache.shared.thumbnail(forAlbum: album.title, artist: album.artist) {
            artworkKey = nil
            coverView.image = image
            return
        }
        let key = album.id
        artworkKey = key
        coverView.image = nil
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: album.title, artist: album.artist) { [weak self] image in
            guard let self, self.artworkKey == key else { return }
            self.coverView.fadeIn(image)
        }
    }
}

/// A person or band as a round portrait over their name and a line or two about them: a member with their
/// instruments and years, a band a person plays in, an artist fans also like.
final class ArtistPortraitCell: UICollectionViewCell {

    static let side: CGFloat = 112

    private let portrait = UIImageView()
    private let initialsLabel = UILabel()
    private let nameLabel = UILabel()
    private let detailLabel = UILabel()
    private let yearsLabel = UILabel()
    private var loading: Task<Void, Never>?
    private var shownName: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.highlightsUnderPointer(cornerRadius: 16)
        portrait.contentMode = .scaleAspectFill
        portrait.clipsToBounds = true
        portrait.layer.cornerRadius = Self.side / 2
        portrait.backgroundColor = .white.withAlphaComponent(0.1)
        initialsLabel.font = .systemFont(ofSize: 34, weight: .bold)
        initialsLabel.textColor = .white.withAlphaComponent(0.7)
        initialsLabel.textAlignment = .center
        initialsLabel.translatesAutoresizingMaskIntoConstraints = false
        portrait.addSubview(initialsLabel)

        nameLabel.font = .scaled(.subheadline, size: 15, weight: .semibold)
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.textColor = .white
        nameLabel.textAlignment = .center
        nameLabel.numberOfLines = 2
        detailLabel.font = .scaled(.caption1, size: 12, weight: .regular)
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.textColor = .white.withAlphaComponent(0.6)
        detailLabel.textAlignment = .center
        detailLabel.numberOfLines = 2
        yearsLabel.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .monospacedDigitSystemFont(ofSize: 11, weight: .medium), maximumPointSize: 18)
        yearsLabel.adjustsFontForContentSizeCategory = true
        yearsLabel.textColor = .white.withAlphaComponent(0.4)
        yearsLabel.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [portrait, nameLabel, detailLabel, yearsLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 4
        stack.setCustomSpacing(10, after: portrait)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            portrait.widthAnchor.constraint(equalToConstant: Self.side),
            portrait.heightAnchor.constraint(equalToConstant: Self.side),
            initialsLabel.centerXAnchor.constraint(equalTo: portrait.centerXAnchor),
            initialsLabel.centerYAnchor.constraint(equalTo: portrait.centerYAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { contentView.midgarShowsPress(isHighlighted) }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loading?.cancel()
        loading = nil
        shownName = nil
        portrait.image = nil
    }

    /// Where a portrait comes from: the library's artist photo search for an artist the library holds, the
    /// Wikimedia Commons photo Wikidata names for a member, or nothing but initials.
    enum Photo: Equatable {
        case search
        case commons(URL)
        case initials
    }

    func configure(name: String, detail: String?, years: String?, photo: Photo = .search) {
        nameLabel.text = name
        detailLabel.text = detail
        detailLabel.isHidden = detail == nil
        yearsLabel.text = years
        yearsLabel.isHidden = years == nil
        accessibilityLabel = [name, detail, years].compactMap { $0 }.joined(separator: ", ")
        let identity = "\(name)|\(photo)"
        guard shownName != identity else { return }
        shownName = identity
        initialsLabel.text = Self.initials(name)
        initialsLabel.isHidden = false
        portrait.image = nil
        loading?.cancel()
        guard photo != .initials else { return }
        loading = Task { [weak self] in
            let image: UIImage? = switch photo {
            case .commons(let url): await ArtistPortraitService.shared.image(url)
            default: await ArtistImageService.shared.image(for: name)
            }
            guard !Task.isCancelled, let self, self.shownName == identity, let image else { return }
            self.initialsLabel.isHidden = true
            UIView.transition(with: self.portrait, duration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.25, options: .transitionCrossDissolve) {
                self.portrait.image = image
            }
        }
    }

    /// The first letters of the first and last words, "KC" for Kurt Cobain, shown until the photo arrives.
    private static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "\u{2010}" }).filter { $0.first?.isLetter == true }
        let letters = [words.first, words.count > 1 ? words.last : nil].compactMap { $0?.first.map(String.init) }
        return letters.joined().uppercased()
    }
}

/// A section's title, with chips to switch what it shows and an optional button at the trailing end.
final class ArtistSectionHeaderView: UICollectionReusableView {

    static let kind = "artist-section-header"

    private let titleLabel = UILabel()
    private let trailingButton = UIButton(type: .system)
    private let chipScroller = UIScrollView()
    private let chipRow = UIStackView()
    private var onTrailing: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.font = .scaled(.title2, size: 22, weight: .bold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 2
        titleLabel.accessibilityTraits = .header

        var config = UIButton.Configuration.plain()
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 0)
        config.baseForegroundColor = .white.withAlphaComponent(0.7)
        trailingButton.configuration = config
        trailingButton.titleLabel?.adjustsFontForContentSizeCategory = true
        trailingButton.setContentHuggingPriority(.required, for: .horizontal)
        trailingButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        trailingButton.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.onTrailing?()
        }, for: .touchUpInside)

        let titleRow = UIStackView(arrangedSubviews: [titleLabel, trailingButton])
        titleRow.alignment = .firstBaseline
        titleRow.spacing = 8

        chipRow.spacing = 8
        chipRow.translatesAutoresizingMaskIntoConstraints = false
        chipScroller.showsHorizontalScrollIndicator = false
        chipScroller.alwaysBounceHorizontal = false
        chipScroller.clipsToBounds = false
        chipScroller.addSubview(chipRow)

        let column = UIStackView(arrangedSubviews: [titleRow, chipScroller])
        column.axis = .vertical
        column.spacing = 12
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            chipRow.topAnchor.constraint(equalTo: chipScroller.contentLayoutGuide.topAnchor),
            chipRow.bottomAnchor.constraint(equalTo: chipScroller.contentLayoutGuide.bottomAnchor),
            chipRow.leadingAnchor.constraint(equalTo: chipScroller.contentLayoutGuide.leadingAnchor),
            chipRow.trailingAnchor.constraint(equalTo: chipScroller.contentLayoutGuide.trailingAnchor),
            chipRow.heightAnchor.constraint(equalTo: chipScroller.frameLayoutGuide.heightAnchor),
            column.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// `chips` are titles with the selected one's index; `onChip` hears a new pick.
    func configure(
        title: String,
        chips: [String] = [],
        selected: Int = 0,
        accent: UIColor = .white,
        onChip: ((Int) -> Void)? = nil,
        trailing: String? = nil,
        onTrailing: (() -> Void)? = nil
    ) {
        titleLabel.text = title
        self.onTrailing = onTrailing
        trailingButton.isHidden = trailing == nil
        trailingButton.configuration?.attributedTitle = trailing.map {
            AttributedString($0, attributes: AttributeContainer([.font: UIFont.scaled(.subheadline, size: 15, weight: .semibold)]))
        }
        chipRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        chipScroller.isHidden = chips.count < 2
        for (index, chip) in chips.enumerated() {
            chipRow.addArrangedSubview(Self.chip(chip, on: index == selected, accent: accent) {
                UISelectionFeedbackGenerator().selectionChanged()
                onChip?(index)
            })
        }
    }

    private static func chip(_ title: String, on: Bool, accent: UIColor, action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        config.baseBackgroundColor = on ? accent : .white.withAlphaComponent(0.1)
        config.baseForegroundColor = on ? .black : .white
        config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)
        config.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: UIFont.scaled(.subheadline, size: 14, weight: .semibold, maxSize: 22)]))
        let button = UIButton(configuration: config, primaryAction: UIAction { _ in action() })
        button.accessibilityTraits = on ? [.button, .selected] : .button
        return button
    }
}

/// The artist's story: the opening of their Wikipedia article in the app's language, or Last.fm's biography when
/// Wikipedia has none. Six lines until Read More; the pages it opens sit under it, Grokipedia before Wikipedia,
/// each wearing its own mark.
final class ArtistStoryCell: UICollectionViewCell {

    var onToggle: (() -> Void)?
    var onLink: ((URL) -> Void)?

    private static let collapsedLines = 6

    private let bodyLabel = UILabel()
    private let moreButton = UIButton(type: .system)
    private let linksStack = UIStackView()
    private var links: [ArtistStoryLink] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        bodyLabel.font = .scaled(.body, size: 16, weight: .regular)
        bodyLabel.adjustsFontForContentSizeCategory = true
        bodyLabel.textColor = .white.withAlphaComponent(0.85)
        bodyLabel.numberOfLines = Self.collapsedLines

        var more = UIButton.Configuration.plain()
        more.contentInsets = .zero
        more.baseForegroundColor = .white
        moreButton.configuration = more
        moreButton.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.onToggle?()
        }, for: .touchUpInside)

        linksStack.spacing = 16
        linksStack.alignment = .center

        let footer = UIStackView(arrangedSubviews: [moreButton, UIView(), linksStack])
        footer.alignment = .center
        let stack = UIStackView(arrangedSubviews: [bodyLabel, footer])
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        bodyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let reading = stack.widthAnchor.constraint(lessThanOrEqualToConstant: 720)
        let fill = stack.widthAnchor.constraint(equalTo: contentView.widthAnchor)
        fill.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor),
            reading,
            fill,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(text: String, expanded: Bool, links: [ArtistStoryLink]) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.paragraphSpacing = 10
        bodyLabel.attributedText = NSAttributedString(string: text, attributes: [.paragraphStyle: style])
        bodyLabel.numberOfLines = expanded ? 0 : Self.collapsedLines
        let long = text.count > 360 || text.contains("\n\n")
        moreButton.isHidden = !long
        moreButton.configuration?.attributedTitle = AttributedString(
            expanded ? String(localized: "Show Less") : String(localized: "Read More"),
            attributes: AttributeContainer([.font: UIFont.scaled(.subheadline, size: 15, weight: .semibold)])
        )
        guard links != self.links else { return }
        self.links = links
        linksStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        links.forEach { linksStack.addArrangedSubview(linkButton($0)) }
        linksStack.isHidden = links.isEmpty
    }

    /// One page under the story: its brand mark before the name, or the name before an arrow for a page without one.
    private func linkButton(_ link: ArtistStoryLink) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)
        configuration.baseForegroundColor = .white.withAlphaComponent(0.6)
        configuration.attributedTitle = AttributedString(
            link.label, attributes: AttributeContainer([.font: UIFont.scaled(.footnote, size: 13, weight: .medium)])
        )
        if let mark = link.mark {
            configuration.image = UIImage.brandMark(mark, side: 16)
            configuration.imagePlacement = .leading
            configuration.imagePadding = 5
        } else {
            configuration.image = UIImage(systemName: "arrow.up.forward", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
            configuration.imagePlacement = .trailing
            configuration.imagePadding = 4
        }
        let button = UIButton(configuration: configuration)
        button.accessibilityTraits = .link
        button.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.onLink?(link.url)
        }, for: .touchUpInside)
        return button
    }
}

extension UIImage {

    /// A brand mark from the asset catalog (`brand-grokipedia`, `brand-wikipedia`) drawn into a square of `side`
    /// points and returned as a template, so it takes the tint of the text beside it.
    static func brandMark(_ name: String, side: CGFloat) -> UIImage? {
        guard let source = UIImage(named: name) else { return nil }
        let size = CGSize(width: side, height: side)
        let scale = min(side / source.size.width, side / source.size.height)
        let drawn = CGSize(width: source.size.width * scale, height: source.size.height * scale)
        let origin = CGPoint(x: (side - drawn.width) / 2, y: (side - drawn.height) / 2)
        return UIGraphicsImageRenderer(size: size).image { _ in
            source.draw(in: CGRect(origin: origin, size: drawn))
        }.withRenderingMode(.alwaysTemplate)
    }
}

/// One labelled fact: "FORMED" over "1987", "GENRES" over "grunge, alternative rock".
final class ArtistFactCell: UICollectionViewCell {

    private let labelLabel = UILabel()
    private let valueLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        labelLabel.font = .scaled(.caption2, size: 11, weight: .semibold, maxSize: 18)
        labelLabel.adjustsFontForContentSizeCategory = true
        labelLabel.textColor = .white.withAlphaComponent(0.45)
        valueLabel.font = .scaled(.body, size: 16, weight: .medium)
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.textColor = .white
        valueLabel.numberOfLines = 0
        let stack = UIStackView(arrangedSubviews: [labelLabel, valueLabel])
        stack.axis = .vertical
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ fact: ArtistPageCopy.Fact) {
        labelLabel.attributedText = NSAttributedString(string: fact.label.localizedUppercase, attributes: [.kern: 0.8])
        valueLabel.text = fact.value
        accessibilityLabel = "\(fact.label): \(fact.value)"
    }
}

/// A link out to the artist's own corners of the web, as a glass chip.
final class ArtistLinkCell: UICollectionViewCell {

    private let iconView = UIImageView()
    private let titleLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .white.withAlphaComponent(0.1)
        contentView.layer.cornerRadius = 19
        contentView.layer.cornerCurve = .continuous
        contentView.highlightsUnderPointer(cornerRadius: 19)
        iconView.tintColor = .white
        iconView.contentMode = .scaleAspectFit
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        titleLabel.font = .scaled(.subheadline, size: 14, weight: .semibold, maxSize: 22)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        let row = UIStackView(arrangedSubviews: [iconView, titleLabel])
        row.spacing = 7
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 38),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 9),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -9),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .link
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { contentView.midgarShowsPress(isHighlighted) }
    }

    func configure(kind: ArtistLinkKind) {
        iconView.image = UIImage(systemName: ArtistPageCopy.linkSymbol(kind))
        titleLabel.text = ArtistPageCopy.link(kind)
        accessibilityLabel = titleLabel.text
    }
}

/// The quiet line at the foot of the page that names where its details came from.
final class ArtistFooterCell: UICollectionViewCell {

    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .scaled(.caption1, size: 12, weight: .regular)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white.withAlphaComponent(0.4)
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(text: String) {
        label.text = text
    }
}
