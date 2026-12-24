import FlaccyCore
import UIKit

extension AlbumDetailViewController {

    func sizeHeaderToFit() {
        guard let header = tableView.tableHeaderView else { return }
        let size = header.systemLayoutSizeFitting(
            CGSize(width: tableView.bounds.width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        guard header.frame.size.height != size.height else { return }
        header.frame.size.height = size.height
        tableView.tableHeaderView = header
    }

    /// The space the header and the song rows keep from the page's edges.
    static let margin: CGFloat = 20

    /// Builds the header's pieces once; `applyHeaderStyle()` decides where they live: beside the cover over the rows, or
    /// as a column beside them.
    func buildHeaderComponents() {
        setupArtworkCard()

        titleLabel.text = album.title
        titleLabel.font = .scaled(.title2, size: 24, weight: .bold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 3
        titleLabel.accessibilityTraits = .header

        var artist = UIButton.Configuration.plain()
        artist.title = album.artist
        artist.baseForegroundColor = .white.withAlphaComponent(0.85)
        artist.sitFlush(vertical: 3)
        artist.titleLineBreakMode = .byTruncatingTail
        artist.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = .scaled(.callout, size: 16, weight: .semibold)
            return outgoing
        }
        let artistButton = UIButton(configuration: artist, primaryAction: UIAction { [weak self] _ in self?.artistTapped() })
        artistButton.contentHorizontalAlignment = .leading
        artistButton.accessibilityHint = String(localized: "Shows the artist's albums")

        for label in [metaLabel, sizeLabel] {
            label.font = .scaled(.footnote, size: 13, weight: .regular)
            label.adjustsFontForContentSizeCategory = true
            label.textColor = .white.withAlphaComponent(0.6)
            label.numberOfLines = 0
        }
        renderMetaLine(year: album.year, genre: album.genre)
        sizeLabel.text = sizeLine()

        playCountLabel.font = .scaled(.footnote, size: 13, weight: .semibold)
        playCountLabel.adjustsFontForContentSizeCategory = true
        playCountLabel.textColor = accentColor
        playCountLabel.numberOfLines = 0
        playCountLabel.isHidden = true

        for line in [titleLabel, artistButton, metaLabel, sizeLabel, playCountLabel] { infoStack.addArrangedSubview(line) }
        infoStack.axis = .vertical
        infoStack.spacing = 3
        infoStack.alignment = .leading

        chipsRow = SidewaysRow(chipsStack, inset: Self.margin)
        chipsStack.axis = .horizontal
        chipsStack.spacing = 8
        chipsRow.accessibilityIdentifier = "album.chips"
        showChips(tags: [])

        actionRow = buildActionRow()
    }

    /// The quality of the songs, then the tags listeners give the artist, on one row that runs from edge to edge. The
    /// genre the page already names is not said twice.
    func showChips(tags: [String]) {
        chipsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if let summary = DetailChip.albumQualitySummary(tracks: album.tracks) {
            chipsStack.addArrangedSubview(DetailChip.pill(
                text: summary, systemImage: "waveform", accessibilityPrefix: String(localized: "Audio quality")
            ))
        }
        for tag in tags where !isNamedInMetaLine(tag) { chipsStack.addArrangedSubview(DetailChip.genre(tag)) }
        chipsRow.isHidden = chipsStack.arrangedSubviews.isEmpty
    }

    private func isNamedInMetaLine(_ tag: String) -> Bool {
        shownGenre?.compare(tag, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    /// Arranges the header for the room this page was given: the cover beside the title over the rows, or the cover and
    /// details in a column that leaves the whole other half to the tracks. Text at an accessibility size has no room
    /// beside a cover, so there everything stands under it. Each size works its cover out from the room, so the header is
    /// rebuilt when that changes: a page pushed while the phone turned kept a cover sized for the taller screen and hid
    /// the title and Play under the tab bar. A fold running down the page, reported only after a first layout pass, moves
    /// the column's edge to the fold, so it is rebuilt when that changes too. It is called from the layout pass alone:
    /// pieces moved while a new text size is still on its way to them are measured at the old one.
    func applyHeaderStyle() {
        let usable = view.safeAreaLayoutGuide.layoutFrame.size
        guard usable.width > 1 else { return }
        let style = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            ? .stacked
            : AdaptiveLayout.albumHeaderStyle(forSize: usable)
        let resized = abs(usable.width - appliedHeaderSize.width) > 1
            || (style == .sideBySide && abs(usable.height - appliedHeaderSize.height) > 1)
        let fold = view.verticalFoldSpan
        guard style != appliedHeaderStyle || resized || fold != appliedHeaderFold else { return }
        appliedHeaderStyle = style
        appliedHeaderSize = usable
        appliedHeaderFold = fold
        NSLayoutConstraint.deactivate(headerLayoutConstraints)
        headerLayoutConstraints = []
        headerColumn.removeFromSuperview()
        tableView.tableHeaderView = nil
        for piece in [artworkCard, infoStack, chipsRow, actionRow] as [UIView] { piece.removeFromSuperview() }

        switch style {
        case .stacked: installStackedHeader()
        case .banner: usable.width >= Self.wideBannerWidth ? installWideBannerHeader() : installBannerHeader()
        case .sideBySide: installColumnHeader()
        }
        tableLeading.isActive = style != .sideBySide
        tableColumnLeading.isActive = style == .sideBySide
        view.setNeedsLayout()
    }

    /// From this width on, the tags and the buttons fit beside the cover too.
    static let wideBannerWidth: CGFloat = 600

    /// Puts `piece` in a view of its own that keeps the page's margin on both sides, so that it can stand in one column
    /// with the row of tags, which runs from edge to edge.
    private func withMargins(_ piece: UIView, centered: Bool = false) -> UIView {
        let host = UIView()
        piece.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(piece)
        var constraints = [
            piece.topAnchor.constraint(equalTo: host.topAnchor),
            piece.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ]
        if centered {
            constraints.append(piece.centerXAnchor.constraint(equalTo: host.centerXAnchor))
        } else {
            constraints += [
                piece.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: Self.margin),
                piece.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -Self.margin),
            ]
        }
        NSLayoutConstraint.activate(constraints)
        return host
    }

    /// Hangs a finished column over the rows.
    private func hangOverRows(_ column: UIStackView, _ more: [NSLayoutConstraint]) {
        let container = UIView()
        column.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(column)
        let guide = container.safeAreaLayoutGuide
        let leading = column.leadingAnchor.constraint(equalTo: guide.leadingAnchor)
        let trailing = column.trailingAnchor.constraint(equalTo: guide.trailingAnchor)
        let bottom = column.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10)
        for constraint in [leading, trailing] { constraint.priority = .almostRequired }
        bottom.priority = .defaultHigh
        let constraints = [column.topAnchor.constraint(equalTo: container.topAnchor, constant: 6), leading, trailing, bottom] + more
        NSLayoutConstraint.activate(constraints)
        headerLayoutConstraints = constraints
        tableView.tableHeaderView = container
    }

    private func column(_ pieces: [UIView], spacing: CGFloat) -> UIStackView {
        let column = UIStackView(arrangedSubviews: pieces)
        column.axis = .vertical
        column.spacing = spacing
        return column
    }

    func installStackedHeader() {
        let side = min(view.safeAreaLayoutGuide.layoutFrame.width * 0.6, 340)
        hangOverRows(
            column([withMargins(artworkCard, centered: true), withMargins(infoStack), chipsRow, withMargins(actionRow)], spacing: 16),
            [artworkCard.widthAnchor.constraint(equalToConstant: side)]
        )
    }

    /// The phone's header: a cover two fifths of the page wide with everything known about the album beside it, then the
    /// tags and the buttons across the page.
    func installBannerHeader() {
        let side = min(max(view.safeAreaLayoutGuide.layoutFrame.width * 0.4, 120), 240)
        let top = UIStackView(arrangedSubviews: [artworkCard, infoStack])
        top.spacing = 16
        top.alignment = .center
        hangOverRows(
            column([withMargins(top), chipsRow, withMargins(actionRow)], spacing: 14),
            [artworkCard.widthAnchor.constraint(equalToConstant: side)]
        )
    }

    /// The header of a page wide enough to put the tags and the buttons beside the cover as well.
    func installWideBannerHeader() {
        let side = min(view.safeAreaLayoutGuide.layoutFrame.width * 0.34, 260)
        let details = column([withMargins(infoStack), chipsRow, withMargins(actionRow)], spacing: 14)
        let cover = UIView()
        artworkCard.translatesAutoresizingMaskIntoConstraints = false
        cover.addSubview(artworkCard)
        let row = UIStackView(arrangedSubviews: [cover, details])
        row.alignment = .center
        hangOverRows(row, [
            artworkCard.widthAnchor.constraint(equalToConstant: side),
            artworkCard.topAnchor.constraint(equalTo: cover.topAnchor),
            artworkCard.bottomAnchor.constraint(equalTo: cover.bottomAnchor),
            artworkCard.leadingAnchor.constraint(equalTo: cover.leadingAnchor, constant: Self.margin),
            artworkCard.trailingAnchor.constraint(equalTo: cover.trailingAnchor),
        ])
    }

    /// Where the header column ends and the tracks begin when a fold runs
    /// down the page: the cover, details and buttons on the leading page,
    /// every track on the other.
    var headerColumnFold: AdaptiveLayout.FoldHalves? {
        let insets = view.safeAreaInsets
        return AdaptiveLayout.foldHalves(
            content: insets.left...(view.bounds.width - insets.right), fold: view.verticalFoldSpan,
            leadingMinimum: Self.headerColumnMinimumWidth, trailingMinimum: Self.headerColumnMinimumWidth
        )
    }

    /// Wide enough for Play and Shuffle to keep their labels beside the queue and share buttons.
    static let headerColumnMinimumWidth: CGFloat = 360

    /// Below this height (any iPhone on its side) the column puts a small cover beside the title,
    /// so Play and Shuffle sit above the tab bar instead of under it.
    static let headerColumnShortHeight: CGFloat = 440

    func installColumnHeader() {
        let usable = view.safeAreaLayoutGuide.layoutFrame.size
        let short = usable.height < Self.headerColumnShortHeight
        let fold = short ? nil : headerColumnFold
        let artworkSide = short
            ? min(usable.height * 0.3, 110)
            : min((fold?.leading ?? max(usable.width * 0.4, 240)) - 2 * Self.margin, usable.height * 0.46, 380)
        let columnWidth = fold?.leading ?? max(short ? 0 : artworkSide + 2 * Self.margin, Self.headerColumnMinimumWidth)
        tableColumnLeading.constant = fold?.gap ?? 0
        headerColumn.translatesAutoresizingMaskIntoConstraints = false
        headerColumn.showsVerticalScrollIndicator = false
        headerColumn.alwaysBounceVertical = false
        headerColumn.contentInsetAdjustmentBehavior = .always
        view.addSubview(headerColumn)
        let lead: UIView
        if short {
            let row = UIStackView(arrangedSubviews: [artworkCard, infoStack])
            row.spacing = 14
            row.alignment = .center
            lead = withMargins(row)
        } else {
            lead = column([withMargins(artworkCard, centered: true), withMargins(infoStack)], spacing: 16)
        }
        let mainStack = column([lead, chipsRow, withMargins(actionRow)], spacing: 14)
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        headerColumn.addSubview(mainStack)
        let guide = view.safeAreaLayoutGuide
        let side = artworkCard.widthAnchor.constraint(equalToConstant: artworkSide)
        side.priority = .defaultHigh
        let constraints = [
            headerColumn.topAnchor.constraint(equalTo: view.topAnchor),
            headerColumn.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            headerColumn.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            headerColumn.widthAnchor.constraint(equalToConstant: columnWidth),
            mainStack.topAnchor.constraint(equalTo: headerColumn.contentLayoutGuide.topAnchor, constant: 6),
            mainStack.bottomAnchor.constraint(equalTo: headerColumn.contentLayoutGuide.bottomAnchor, constant: -24),
            mainStack.leadingAnchor.constraint(equalTo: headerColumn.frameLayoutGuide.leadingAnchor),
            mainStack.trailingAnchor.constraint(equalTo: headerColumn.frameLayoutGuide.trailingAnchor),
            side,
        ]
        NSLayoutConstraint.activate(constraints)
        headerLayoutConstraints = constraints
    }

    func setupArtworkCard() {
        artworkCard.layer.shadowColor = UIColor.black.cgColor
        artworkCard.layer.shadowOpacity = 0.45
        artworkCard.layer.shadowOffset = CGSize(width: 0, height: 12)
        artworkCard.layer.shadowRadius = 28
        addMotionParallax(to: artworkCard)

        artworkView.contentMode = .scaleAspectFill
        artworkView.clipsToBounds = true
        artworkView.shapeAsCover(radius: 16)
        artworkView.layer.cornerCurve = .continuous
        artworkView.backgroundColor = UIColor.white.withAlphaComponent(0.08)
        artworkView.tintColor = UIColor.white.withAlphaComponent(0.35)
        artworkView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 56, weight: .ultraLight)
        artworkView.isAccessibilityElement = true
        artworkView.accessibilityLabel = String(localized: "Album artwork for \(album.title)")
        artworkView.isUserInteractionEnabled = true
        artworkView.addInteraction(UIContextMenuInteraction(delegate: self))
        artworkView.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: String(localized: "Edit Artwork")) { [weak self] _ in
                self?.presentArtworkEditor()
                return true
            },
        ]

        if let artwork = resolvedArtwork() {
            artworkView.image = artwork
        } else {
            artworkView.contentMode = .center
            artworkView.image = UIImage(systemName: "music.note")
        }
        sharpenArtworkIfNeeded()

        artworkView.translatesAutoresizingMaskIntoConstraints = false
        for axis in [NSLayoutConstraint.Axis.horizontal, .vertical] {
            artworkView.setContentCompressionResistancePriority(.defaultLow, for: axis)
            artworkView.setContentHuggingPriority(.defaultLow, for: axis)
        }
        artworkCard.addSubview(artworkView)
        NSLayoutConstraint.activate([
            artworkView.topAnchor.constraint(equalTo: artworkCard.topAnchor),
            artworkView.leadingAnchor.constraint(equalTo: artworkCard.leadingAnchor),
            artworkView.trailingAnchor.constraint(equalTo: artworkCard.trailingAnchor),
            artworkView.bottomAnchor.constraint(equalTo: artworkCard.bottomAnchor),
            artworkView.heightAnchor.constraint(equalTo: artworkView.widthAnchor),
        ])
    }

    /// Loads the full-size cover when the page opened on the small one the list had, or on none. A cover already on
    /// screen only gains detail, so it is swapped in place and keeps the colours the page took from it.
    func sharpenArtworkIfNeeded() {
        guard album.artwork == nil,
              AlbumArtworkCache.shared.artwork(forAlbum: album.title, artist: album.artist) == nil else { return }
        let opensOnCover = resolvedArtwork() != nil
        AlbumArtworkCache.shared.loadArtwork(forAlbum: album.title, artist: album.artist) { [weak self] image in
            guard let self, let image else { return }
            self.artworkView.contentMode = .scaleAspectFill
            guard !opensOnCover else {
                self.artworkView.image = image
                return
            }
            self.artworkView.fadeIn(image)
            self.applyPalette(from: image, animated: true)
        }
    }

    /// Device-tilt parallax matching the Now Playing artwork card; skipped
    /// under Reduce Motion.
    func addMotionParallax(to card: UIView) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let horizontal = UIInterpolatingMotionEffect(keyPath: "center.x", type: .tiltAlongHorizontalAxis)
        horizontal.minimumRelativeValue = -14
        horizontal.maximumRelativeValue = 14
        let vertical = UIInterpolatingMotionEffect(keyPath: "center.y", type: .tiltAlongVerticalAxis)
        vertical.minimumRelativeValue = -10
        vertical.maximumRelativeValue = 10
        let group = UIMotionEffectGroup()
        group.motionEffects = [horizontal, vertical]
        card.addMotionEffect(group)
    }

    /// Play and Shuffle by name, then the buttons that need no more than their symbol: Download for an album with songs on
    /// a server, Add to Queue and Share.
    func buildActionRow() -> UIView {
        let playTitle = String(localized: "Play")
        let shuffleTitle = String(localized: "Shuffle")
        let play = LiquidGlass.actionCapsule(
            title: playTitle, systemImage: "play.fill", maximumPointSize: AlbumActionRow.largestTitle, symbolYields: true
        ) { [weak self] in
            self?.playTapped()
        }
        let shuffle = LiquidGlass.actionCapsule(
            title: shuffleTitle, systemImage: "shuffle", maximumPointSize: AlbumActionRow.largestTitle, symbolYields: true
        ) { [weak self] in
            self?.shuffleTapped()
        }
        let queue = LiquidGlass.iconCapsule(
            systemImage: "text.append", accessibilityLabel: String(localized: "Add album to queue"),
            width: AlbumActionRow.iconWidth
        ) { [weak self] in
            self?.addAlbumToQueue()
        }
        let share = LiquidGlass.iconCapsule(
            systemImage: "square.and.arrow.up", accessibilityLabel: String(localized: "Share album"),
            width: AlbumActionRow.iconWidth
        ) { [weak self] in
            guard let self else { return }
            self.shareAlbumViaSonglink(self.album, from: self.view)
        }
        let button = DownloadButton(style: .icon, host: self)
        let download = LiquidGlass.capsule(hosting: button, height: 48)
        download.widthAnchor.constraint(equalToConstant: AlbumActionRow.iconWidth).isActive = true
        let remote = album.tracks.compactMap { $0.remoteSong?.path }
        download.isHidden = remote.isEmpty
        button.follow(remote)
        let row = AlbumActionRow(named: [(playTitle, play), (shuffleTitle, shuffle)], symbols: [download, queue, share])
        row.onRowsChange = { [weak self] in self?.view.setNeedsLayout() }
        return LiquidGlass.grouping(row)
    }

    /// How many songs the album has and how long they play.
    func sizeLine() -> String {
        let seconds = album.tracks.reduce(0) { $0 + Int($1.duration) }
        let count = album.tracks.count
        return String(localized: "\(count) tracks \u{00B7} \(LengthCopy.length(minutes: max(1, seconds / 60)))").dotsKept
    }
}

/// The album page's actions on one row: the named ones share what the symbols leave. Where a name does not fit into its
/// share, as Play does in Russian on a small iPhone, the names get a row of their own above the symbols, and at
/// accessibility text sizes a row each, so none is ever cut or broken inside a word. `LiquidGlass.grouping` keeps the
/// glass capsules merging as one group.
final class AlbumActionRow: UIView {

    static let iconWidth: CGFloat = 50
    static let largestTitle: CGFloat = 22
    private static let spacing: CGFloat = 8
    /// What a capsule keeps free around its title, and a little that rounding may take.
    private static let titleInsets: CGFloat = 18

    /// Called when the actions took another number of rows, which changes the height of the header they stand in.
    var onRowsChange: (() -> Void)?

    private enum Rows {
        case one
        case two
        case oneForEach
    }

    private let titles: [String]
    private let icons: UIStackView
    private let named: UIStackView
    private let whole: UIStackView
    private lazy var namedWidth = named.widthAnchor.constraint(equalTo: whole.widthAnchor)
    private var rows = Rows.one

    init(named names: [(title: String, view: UIView)], symbols: [UIView]) {
        titles = names.map(\.title)
        named = UIStackView(arrangedSubviews: names.map(\.view))
        icons = UIStackView(arrangedSubviews: symbols)
        whole = UIStackView(arrangedSubviews: [named, icons])
        super.init(frame: .zero)
        named.distribution = .fillEqually
        for stack in [named, icons, whole] { stack.spacing = Self.spacing }
        whole.translatesAutoresizingMaskIntoConstraints = false
        addSubview(whole)
        NSLayoutConstraint.activate([
            whole.topAnchor.constraint(equalTo: topAnchor),
            whole.leadingAnchor.constraint(equalTo: leadingAnchor),
            whole.trailingAnchor.constraint(equalTo: trailingAnchor),
            whole.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        arrange()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in self.setNeedsLayout() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        let fitting = fittingRows
        guard fitting != rows else { return }
        rows = fitting
        arrange()
        onRowsChange?()
    }

    private var fittingRows: Rows {
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory { return .oneForEach }
        let font = UIFont.scaled(.subheadline, size: 15, weight: .semibold, maxSize: Self.largestTitle)
        let widest = titles.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let symbols = CGFloat(icons.arrangedSubviews.count { !$0.isHidden }) * (Self.iconWidth + Self.spacing)
        let gaps = CGFloat(titles.count - 1) * Self.spacing
        let share = (bounds.width - symbols - gaps) / CGFloat(max(titles.count, 1))
        return widest + Self.titleInsets <= share ? .one : .two
    }

    private func arrange() {
        named.axis = rows == .oneForEach ? .vertical : .horizontal
        whole.axis = rows == .one ? .horizontal : .vertical
        whole.alignment = rows == .one ? .fill : .leading
        namedWidth.isActive = rows != .one
    }
}
