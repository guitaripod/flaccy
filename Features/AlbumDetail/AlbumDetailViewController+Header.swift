import FlaccyCore
import UIKit

extension AlbumDetailViewController {

    func sizeHeaderToFit() {
        for wrapper in [tableView.tableHeaderView, tableView.tableFooterView] {
            guard let wrapper else { continue }
            let size = wrapper.systemLayoutSizeFitting(
                CGSize(width: tableView.bounds.width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            )
            if wrapper.frame.size.height != size.height {
                wrapper.frame.size.height = size.height
                if wrapper === tableView.tableHeaderView {
                    tableView.tableHeaderView = wrapper
                } else {
                    tableView.tableFooterView = wrapper
                }
            }
        }
    }

    /// Builds the three header pieces once; `applyHeaderStyle()` decides where
    /// they live (above the rows, as a banner, or as a column beside them).
    func buildHeaderComponents() {
        setupArtworkCard()

        titleMarquee.text = album.title
        titleMarquee.font = .scaled(.title2, size: 24, weight: .bold)
        titleMarquee.textColor = .white

        let artistButton = UIButton(type: .system)
        artistButton.setTitle(album.artist, for: .normal)
        artistButton.titleLabel?.font = .scaled(.callout, size: 16, weight: .semibold)
        artistButton.titleLabel?.adjustsFontForContentSizeCategory = true
        artistButton.setTitleColor(.white.withAlphaComponent(0.85), for: .normal)
        artistButton.contentHorizontalAlignment = .leading
        artistButton.accessibilityHint = String(localized: "Shows the artist's albums")
        artistButton.addAction(UIAction { [weak self] _ in self?.artistTapped() }, for: .touchUpInside)

        metaLabel.font = .scaled(.footnote, size: 13, weight: .regular)
        metaLabel.adjustsFontForContentSizeCategory = true
        metaLabel.textColor = .white.withAlphaComponent(0.55)
        renderMetaLine(year: album.year, genre: album.genre)

        playCountLabel.font = .scaled(.footnote, size: 13, weight: .semibold)
        playCountLabel.adjustsFontForContentSizeCategory = true
        playCountLabel.textColor = accentColor
        playCountLabel.numberOfLines = 0
        playCountLabel.isHidden = true

        genreChipsHolder.isHidden = true

        let qualityBadgeRow = buildQualityBadgeRow()

        infoStack.addArrangedSubview(titleMarquee)
        infoStack.addArrangedSubview(artistButton)
        infoStack.addArrangedSubview(metaLabel)
        infoStack.addArrangedSubview(playCountLabel)
        infoStack.axis = .vertical
        infoStack.spacing = 2
        infoStack.alignment = .leading
        if let qualityBadgeRow {
            infoStack.addArrangedSubview(qualityBadgeRow)
            infoStack.setCustomSpacing(10, after: metaLabel)
        }
        infoStack.addArrangedSubview(genreChipsHolder)
        infoStack.setCustomSpacing(10, after: qualityBadgeRow ?? metaLabel)
        infoStack.setCustomSpacing(10, after: playCountLabel)
        genreChipsHolder.widthAnchor.constraint(equalTo: infoStack.widthAnchor).isActive = true
        titleMarquee.widthAnchor.constraint(equalTo: infoStack.widthAnchor).isActive = true

        actionRow = buildActionRow()
    }

    /// Arranges the header for the room this page was given. Stacked is the
    /// phone column; the banner puts a modest cover beside the title so rows
    /// start high on a wider page; side by side pins the cover and details in
    /// a column and gives the whole other half to the tracks. The banner and
    /// the column size their cover from the room, so they are rebuilt when it
    /// changes: a page pushed while the phone turned kept a cover sized for the
    /// taller screen and hid the title and Play under the tab bar. A fold
    /// running down the page, reported only after a first layout pass, moves
    /// the column's edge to the fold, so it is rebuilt when that changes too.
    func applyHeaderStyle() {
        let usable = view.safeAreaLayoutGuide.layoutFrame.size
        guard usable.width > 1 else { return }
        let style = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            ? .stacked
            : AdaptiveLayout.detailHeaderStyle(forSize: usable)
        let resized = abs(usable.width - appliedHeaderSize.width) > 1 || abs(usable.height - appliedHeaderSize.height) > 1
        let fold = view.verticalFoldSpan
        guard style != appliedHeaderStyle || (style != .stacked && (resized || fold != appliedHeaderFold)) else { return }
        appliedHeaderStyle = style
        appliedHeaderSize = usable
        appliedHeaderFold = fold
        NSLayoutConstraint.deactivate(headerLayoutConstraints)
        headerLayoutConstraints = []
        headerColumn.removeFromSuperview()
        tableView.tableHeaderView = nil
        for piece in [artworkCard, infoStack, actionRow] { piece.removeFromSuperview() }

        switch style {
        case .stacked: installStackedHeader()
        case .banner: installBannerHeader()
        case .sideBySide: installColumnHeader()
        }
        tableLeading.isActive = style != .sideBySide
        tableColumnLeading.isActive = style == .sideBySide
        view.setNeedsLayout()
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

    func installStackedHeader() {
        let container = UIView()
        let mainStack = UIStackView(arrangedSubviews: [artworkCard, infoStack, actionRow])
        mainStack.axis = .vertical
        mainStack.spacing = 18
        mainStack.setCustomSpacing(22, after: artworkCard)
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(mainStack)
        let guide = container.safeAreaLayoutGuide
        let leading = mainStack.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 24)
        let trailing = mainStack.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -24)
        let bottom = mainStack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -20)
        for constraint in [leading, trailing] { constraint.priority = .almostRequired }
        bottom.priority = .defaultHigh
        let cardWidth = artworkCard.widthAnchor.constraint(equalTo: mainStack.widthAnchor, multiplier: 0.8)
        cardWidth.priority = .defaultHigh
        let cardCap = artworkCard.widthAnchor.constraint(lessThanOrEqualToConstant: 340)
        let constraints = [
            mainStack.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            artworkCard.centerXAnchor.constraint(equalTo: mainStack.centerXAnchor),
            leading, trailing, bottom, cardWidth, cardCap,
        ]
        NSLayoutConstraint.activate(constraints)
        headerLayoutConstraints = constraints
        tableView.tableHeaderView = container
    }

    func installBannerHeader() {
        let container = UIView()
        let artworkSide = min(max(view.safeAreaLayoutGuide.layoutFrame.width * 0.36, 120), 260)
        let topRow = UIStackView(arrangedSubviews: [artworkCard, infoStack])
        topRow.axis = .horizontal
        topRow.spacing = 18
        topRow.alignment = .center
        let mainStack = UIStackView(arrangedSubviews: [topRow, actionRow])
        mainStack.axis = .vertical
        mainStack.spacing = 16
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(mainStack)
        let guide = container.safeAreaLayoutGuide
        let leading = mainStack.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 24)
        let trailing = mainStack.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -24)
        let bottom = mainStack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16)
        for constraint in [leading, trailing] { constraint.priority = .almostRequired }
        bottom.priority = .defaultHigh
        let constraints = [
            mainStack.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            artworkCard.widthAnchor.constraint(equalToConstant: artworkSide),
            leading, trailing, bottom,
        ]
        NSLayoutConstraint.activate(constraints)
        headerLayoutConstraints = constraints
        tableView.tableHeaderView = container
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
            : min((fold?.leading ?? max(usable.width * 0.4, 240)) - 40, usable.height * 0.42, 340)
        let columnWidth = fold?.leading ?? max(short ? 0 : artworkSide + 40, Self.headerColumnMinimumWidth)
        tableColumnLeading.constant = fold?.gap ?? 0
        headerColumn.translatesAutoresizingMaskIntoConstraints = false
        headerColumn.showsVerticalScrollIndicator = false
        headerColumn.alwaysBounceVertical = false
        headerColumn.contentInsetAdjustmentBehavior = .always
        view.addSubview(headerColumn)
        let lead: UIView
        if short {
            let row = UIStackView(arrangedSubviews: [artworkCard, infoStack])
            row.axis = .horizontal
            row.spacing = 14
            row.alignment = .center
            lead = row
        } else {
            lead = artworkCard
        }
        let mainStack = UIStackView(arrangedSubviews: short ? [lead, actionRow] : [artworkCard, infoStack, actionRow])
        mainStack.axis = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 16
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        headerColumn.addSubview(mainStack)
        let guide = view.safeAreaLayoutGuide
        let constraints = [
            (short ? lead : infoStack).widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            actionRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            headerColumn.topAnchor.constraint(equalTo: view.topAnchor),
            headerColumn.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            headerColumn.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            headerColumn.widthAnchor.constraint(equalToConstant: columnWidth),
            mainStack.topAnchor.constraint(equalTo: headerColumn.contentLayoutGuide.topAnchor, constant: 12),
            mainStack.bottomAnchor.constraint(equalTo: headerColumn.contentLayoutGuide.bottomAnchor, constant: -24),
            mainStack.leadingAnchor.constraint(equalTo: headerColumn.frameLayoutGuide.leadingAnchor, constant: 24),
            mainStack.trailingAnchor.constraint(equalTo: headerColumn.frameLayoutGuide.trailingAnchor, constant: -16),
            artworkCard.widthAnchor.constraint(equalToConstant: artworkSide),
        ]
        constraints.last?.priority = .defaultHigh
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

    /// A left-aligned glass pill summarizing the album's peak audio quality,
    /// or nil when no track carries codec/quality metadata.
    func buildQualityBadgeRow() -> UIView? {
        guard let summary = DetailChip.albumQualitySummary(tracks: album.tracks) else { return nil }
        let pill = DetailChip.pill(text: summary, systemImage: "waveform", accessibilityPrefix: String(localized: "Audio quality"))
        let row = UIStackView(arrangedSubviews: [pill, UIView()])
        row.axis = .horizontal
        row.alignment = .center
        return row
    }

    func buildActionRow() -> UIView {
        let play = LiquidGlass.actionCapsule(
            title: String(localized: "Play"), systemImage: "play.fill", maximumPointSize: 22
        ) { [weak self] in
            self?.playTapped()
        }
        let shuffle = LiquidGlass.actionCapsule(
            title: String(localized: "Shuffle"), systemImage: "shuffle", maximumPointSize: 22
        ) { [weak self] in
            self?.shuffleTapped()
        }
        let queue = LiquidGlass.actionCapsule(
            title: String(localized: "Add to Queue"),
            systemImage: "text.append",
            accessibilityLabel: String(localized: "Add album to queue"),
            maximumPointSize: 22
        ) { [weak self] in
            self?.addAlbumToQueue()
        }
        let share = LiquidGlass.actionCapsule(
            title: String(localized: "Share"),
            systemImage: "square.and.arrow.up",
            accessibilityLabel: String(localized: "Share album"),
            maximumPointSize: 22
        ) { [weak self] in
            guard let self else { return }
            self.shareAlbumViaSonglink(self.album, from: self.view)
        }
        return LiquidGlass.grouping(AlbumActionGrid(play: play, shuffle: shuffle, queue: queue, share: share))
    }

    func buildFooterView() -> UIView {
        let container = UIView()
        let label = UILabel()
        label.font = .scaled(.footnote, size: 13, weight: .regular)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white.withAlphaComponent(0.45)
        label.textAlignment = .center
        label.numberOfLines = 0
        label.text = footerText()
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 24),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -32),
        ])
        let trailing = label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -24)
        trailing.priority = .defaultHigh
        trailing.isActive = true
        return container
    }

    func footerText() -> String {
        let count = album.tracks.count
        let totalSeconds = album.tracks.reduce(0) { $0 + Int($1.duration) }
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let duration = hours > 0
            ? String(localized: "\(hours) hr \(minutes) min")
            : String(localized: "\(minutes) min")
        return String(localized: "\(count) tracks \u{00B7} \(duration)")
    }
}

/// The album page's four actions in as many columns as the page has room for:
/// one row on a wide page, two by two on a phone, and one per row at
/// accessibility text sizes, so no pill is ever squeezed under its own label.
/// `LiquidGlass.grouping` keeps the four glass capsules merging as one group.
final class AlbumActionGrid: UIView {

    private enum Mode {
        case row
        case grid
        case column
    }

    static let singleRowMinimumWidth: CGFloat = 560

    private let actions: [UIView]
    private let rows = UIStackView()
    private var mode: Mode = .grid

    init(play: UIView, shuffle: UIView, queue: UIView, share: UIView) {
        actions = [play, shuffle, queue, share]
        super.init(frame: .zero)
        rows.axis = .vertical
        rows.spacing = 8
        rows.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rows)
        NSLayoutConstraint.activate([
            rows.topAnchor.constraint(equalTo: topAnchor),
            rows.leadingAnchor.constraint(equalTo: leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: trailingAnchor),
            rows.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        apply(.grid)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        apply(preferredMode)
    }

    private var preferredMode: Mode {
        guard !traitCollection.preferredContentSizeCategory.isAccessibilityCategory else { return .column }
        return bounds.width >= Self.singleRowMinimumWidth ? .row : .grid
    }

    private func apply(_ newMode: Mode) {
        guard newMode != mode || rows.arrangedSubviews.isEmpty else { return }
        mode = newMode
        for row in rows.arrangedSubviews {
            row.removeFromSuperview()
        }
        for group in groupedActions(newMode) {
            rows.addArrangedSubview(makeRow(group))
        }
    }

    private func groupedActions(_ mode: Mode) -> [[UIView]] {
        switch mode {
        case .row: [actions]
        case .grid: [Array(actions[0...1]), Array(actions[2...3])]
        case .column: actions.map { [$0] }
        }
    }

    private func makeRow(_ views: [UIView]) -> UIStackView {
        let row = UIStackView(arrangedSubviews: views)
        row.axis = .horizontal
        row.spacing = 8
        row.distribution = .fillEqually
        return row
    }
}
