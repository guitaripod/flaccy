import AVFoundation
import MidgarCore
import AVKit
import Combine
import UIKit

/// The player's title block. It reports a width that has changed after a layout
/// pass, so the badges are placed from the width the block really has instead
/// of one measured mid-transition.
final class InfoBlockView: UIStackView {

    var onWidthChange: ((CGFloat) -> Void)?

    private var lastLaidOutWidth: CGFloat = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        guard abs(bounds.width - lastLaidOutWidth) > 0.5 else { return }
        lastLaidOutWidth = bounds.width
        onWidthChange?(bounds.width)
    }
}

/// The row the cover stands in. It says when the cover has its place, which a turn to the side gives it only after the
/// player's own view has been laid out.
final class CoverRowView: UIView {

    var onLayout: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

/// The box holding the artwork page and the lyrics or queue page. In focus it
/// spans the window so the facing page keeps its touches, which leaves it
/// covering gutters and the controls below the pages; those places belong to
/// whatever sits under this box, so only its own pieces accept a touch.
final class CenterContainerView: UIView {

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        for subview in subviews where subview.isUserInteractionEnabled && !subview.isHidden && subview.alpha > 0.01 {
            if subview.frame.contains(point) { return true }
        }
        return false
    }
}

extension NowPlayingViewController {

    /// Places the three exclusive center states: the artwork column (default),
    /// and the lyrics/queue child content shown below a compact now-playing
    /// header that morphs in when the artwork collapses. The artwork column
    /// stands beside the box the other two are in, under it, so that it can go
    /// under the water by itself while lyrics stay beside it.
    func setupCenterContainer(infoStack: UIStackView) {
        centerContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(artworkGroup)
        view.addSubview(centerContainer)

        artworkGroup.axis = .vertical
        artworkGroup.spacing = 26
        artworkGroup.addArrangedSubview(makeArtworkRow())
        artworkGroup.addArrangedSubview(infoStack)
        artworkGroup.translatesAutoresizingMaskIntoConstraints = false

        setupCompactHeader()
        centerContainer.addSubview(compactHeader)

        stateContentContainer.alpha = 0
        stateContentContainer.isUserInteractionEnabled = false
        stateContentContainer.translatesAutoresizingMaskIntoConstraints = false
        centerContainer.addSubview(stateContentContainer)

        NSLayoutConstraint.activate([
            artworkGroup.leadingAnchor.constraint(equalTo: centerContainer.leadingAnchor),
            artworkGroup.bottomAnchor.constraint(lessThanOrEqualTo: centerContainer.bottomAnchor),
            compactHeader.leadingAnchor.constraint(equalTo: centerContainer.leadingAnchor),
        ])
        compactHeaderTop = compactHeader.topAnchor.constraint(equalTo: centerContainer.topAnchor)
        compactHeaderTop.isActive = true
        compactHeaderTrailing = compactHeader.trailingAnchor.constraint(equalTo: centerContainer.trailingAnchor)
        compactHeaderTrailing.isActive = true
        artworkGroupTop = artworkGroup.topAnchor.constraint(equalTo: centerContainer.topAnchor)
        artworkGroupTop.isActive = true
        artworkGroupTrailing = artworkGroup.trailingAnchor.constraint(equalTo: centerContainer.trailingAnchor)
        artworkGroupTrailing.isActive = true
    }

    func setupCompactHeader() {
        compactHeader.alpha = 0
        compactHeader.isUserInteractionEnabled = false
        compactHeader.translatesAutoresizingMaskIntoConstraints = false
        compactHeader.accessibilityHint = String(localized: "Returns to the artwork")
        compactHeader.accessibilityTraits = .button
        compactHeader.accessibilityIdentifier = "nowplaying.compactHeader"
        compactHeader.addAction(UIAction { [weak self] _ in
            self?.setCenterState(.artwork)
        }, for: .touchUpInside)

        compactArtworkView.contentMode = .scaleAspectFill
        compactArtworkView.clipsToBounds = true
        compactArtworkView.layer.themedCornerRadius = 10
        compactArtworkView.layer.cornerCurve = .continuous
        compactArtworkView.backgroundColor = UIColor.white.withAlphaComponent(0.08)
        compactArtworkView.tintColor = UIColor.white.withAlphaComponent(0.35)
        compactArtworkView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 18, weight: .light)
        compactArtworkView.isUserInteractionEnabled = false

        compactTitleLabel.font = .scaled(.subheadline, size: 15, weight: .semibold)
        compactTitleLabel.adjustsFontForContentSizeCategory = true
        compactTitleLabel.textColor = .white
        compactTitleLabel.lineBreakMode = .byTruncatingTail

        compactArtistLabel.font = .scaled(.caption1, size: 13, weight: .regular)
        compactArtistLabel.adjustsFontForContentSizeCategory = true
        compactArtistLabel.textColor = .white.withAlphaComponent(0.6)
        compactArtistLabel.lineBreakMode = .byTruncatingTail

        let textStack = UIStackView(arrangedSubviews: [compactTitleLabel, compactArtistLabel])
        textStack.axis = .vertical
        textStack.spacing = 1
        textStack.isUserInteractionEnabled = false

        compactChevron.image = UIImage(
            systemName: "chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        )
        compactChevron.tintColor = .white.withAlphaComponent(0.45)
        compactChevron.keepOwnWidth()

        let row = compactRow
        row.addArrangedSubview(compactArtworkView)
        row.addArrangedSubview(textStack)
        row.spacing = 12
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        compactHeader.addSubview(row)
        compactChevron.translatesAutoresizingMaskIntoConstraints = false
        compactHeader.addSubview(compactChevron)
        setupCompactPlayButton()

        NSLayoutConstraint.activate([
            compactArtworkView.widthAnchor.constraint(equalToConstant: 44),
            compactArtworkView.heightAnchor.constraint(equalToConstant: 44),
            compactHeader.heightAnchor.constraint(greaterThanOrEqualToConstant: 52),
            row.topAnchor.constraint(equalTo: compactHeader.topAnchor, constant: 4),
            row.leadingAnchor.constraint(equalTo: compactHeader.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: compactHeader.trailingAnchor, constant: -40),
            compactChevron.trailingAnchor.constraint(equalTo: compactHeader.trailingAnchor),
            compactChevron.centerYAnchor.constraint(equalTo: compactArtworkView.centerYAnchor),
            row.bottomAnchor.constraint(equalTo: compactHeader.bottomAnchor, constant: -4),
            compactPlayButton.trailingAnchor.constraint(equalTo: compactHeader.trailingAnchor, constant: 4),
            compactPlayButton.centerYAnchor.constraint(equalTo: compactArtworkView.centerYAnchor),
            compactPlayButton.widthAnchor.constraint(equalToConstant: 44),
            compactPlayButton.heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    /// Play and pause at the end of the compact header, shown only while the controls are out of the way: aside for
    /// Behind the Song, or gone from under lyrics nobody is touching.
    private func setupCompactPlayButton() {
        compactPlayButton.setImage(UIImage(systemName: "play.fill", withConfiguration: Self.compactPlayIconConfig), for: .normal)
        compactPlayButton.tintColor = .white
        compactPlayButton.accessibilityLabel = String(localized: "Play")
        compactPlayButton.accessibilityIdentifier = "nowplaying.compactHeader.playPause"
        compactPlayButton.alpha = 0
        compactPlayButton.translatesAutoresizingMaskIntoConstraints = false
        compactPlayButton.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.viewModel.togglePlayPause()
        }, for: .touchUpInside)
        compactHeader.addSubview(compactPlayButton)
    }

    static let compactPlayIconConfig = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)


    /// Device-motion parallax: the artwork card drifts opposite the device tilt
    /// so it reads as floating above the backdrop. Skipped under Reduce Motion.
    func addMotionParallax() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let horizontal = UIInterpolatingMotionEffect(keyPath: "center.x", type: .tiltAlongHorizontalAxis)
        horizontal.minimumRelativeValue = -18
        horizontal.maximumRelativeValue = 18
        let vertical = UIInterpolatingMotionEffect(keyPath: "center.y", type: .tiltAlongVerticalAxis)
        vertical.minimumRelativeValue = -12
        vertical.maximumRelativeValue = 12
        let group = UIMotionEffectGroup()
        group.motionEffects = [horizontal, vertical]
        artworkContainer.addMotionEffect(group)
    }

    /// Wraps the artwork card in a full-width row that is always a centered
    /// square. Size is driven only by the row width / max-height cap — never by
    /// the image's intrinsic aspect ratio — so tall covers can't shove transport.
    func makeArtworkRow() -> UIView {
        let row = CoverRowView()
        row.onLayout = { [weak self] in self?.coverDidLayout() }
        row.translatesAutoresizingMaskIntoConstraints = false
        artworkContainer.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(artworkContainer)

        let preferredWidth = artworkContainer.widthAnchor.constraint(equalTo: row.widthAnchor)
        preferredWidth.priority = UILayoutPriority(999)
        artworkPreferredWidth = preferredWidth

        let centered = artworkContainer.centerXAnchor.constraint(equalTo: row.centerXAnchor)
        centered.priority = .defaultLow
        let leadingRoom = artworkContainer.leadingAnchor.constraint(greaterThanOrEqualTo: row.leadingAnchor)
        let trailingRoom = artworkContainer.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor)
        artworkLeadingRoom = leadingRoom
        artworkTrailingRoom = trailingRoom

        NSLayoutConstraint.activate([
            artworkContainer.topAnchor.constraint(equalTo: row.topAnchor),
            artworkContainer.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            centered,
            leadingRoom,
            trailingRoom,
            artworkContainer.widthAnchor.constraint(equalTo: artworkContainer.heightAnchor),
            preferredWidth,
        ])
        return row
    }

    static let coverShadow: Float = 0.45

    func setupArtwork() {
        addMotionParallax()
        artworkContainer.layer.shadowColor = UIColor.black.cgColor
        artworkContainer.layer.shadowOpacity = Self.coverShadow
        artworkContainer.layer.shadowOffset = CGSize(width: 0, height: 14)
        artworkContainer.layer.shadowRadius = 34

        artworkView.contentMode = .scaleAspectFill
        artworkView.clipsToBounds = true
        artworkView.shapeAsCover(radius: 20)
        artworkView.layer.cornerCurve = .continuous
        artworkView.backgroundColor = UIColor.white.withAlphaComponent(0.08)
        artworkView.image = UIImage(systemName: "music.note")
        artworkView.tintColor = UIColor.white.withAlphaComponent(0.35)
        artworkView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 48, weight: .ultraLight)
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        artworkContainer.addSubview(artworkView)
        artworkContainer.isAccessibilityElement = true
        artworkContainer.accessibilityIdentifier = "nowplaying.artwork"
        artworkContainer.accessibilityLabel = String(localized: "Album artwork")
        artworkContainer.accessibilityHint = String(localized: "Swipe left or right with two fingers to change track")
        artworkContainer.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        NSLayoutConstraint.activate([
            artworkView.topAnchor.constraint(equalTo: artworkContainer.topAnchor),
            artworkView.leadingAnchor.constraint(equalTo: artworkContainer.leadingAnchor),
            artworkView.trailingAnchor.constraint(equalTo: artworkContainer.trailingAnchor),
            artworkView.bottomAnchor.constraint(equalTo: artworkContainer.bottomAnchor),
        ])

        setupPeekArtwork()

        artworkContainer.isUserInteractionEnabled = true
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleTrackPan(_:)))
        pan.delegate = self
        pan.delaysTouchesEnded = false
        artworkContainer.addGestureRecognizer(pan)

        let tilt = UILongPressGestureRecognizer(target: self, action: #selector(handleTilt(_:)))
        tilt.minimumPressDuration = 0.18
        tilt.name = Self.coverTiltName
        artworkContainer.addGestureRecognizer(tilt)

        artworkContainer.addInteraction(UIContextMenuInteraction(delegate: self))
    }

    func setupPeekArtwork() {
        peekArtworkView.contentMode = .scaleAspectFill
        peekArtworkView.clipsToBounds = true
        peekArtworkView.layer.themedCornerRadius = 20
        peekArtworkView.layer.cornerCurve = .continuous
        peekArtworkView.backgroundColor = UIColor.white.withAlphaComponent(0.08)
        peekArtworkView.tintColor = UIColor.white.withAlphaComponent(0.35)
        peekArtworkView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 48, weight: .ultraLight)
        peekArtworkView.isHidden = true
        peekArtworkView.isUserInteractionEnabled = false
        peekArtworkView.translatesAutoresizingMaskIntoConstraints = false
        artworkContainer.addSubview(peekArtworkView)
        NSLayoutConstraint.activate([
            peekArtworkView.topAnchor.constraint(equalTo: artworkView.topAnchor),
            peekArtworkView.leadingAnchor.constraint(equalTo: artworkView.leadingAnchor),
            peekArtworkView.trailingAnchor.constraint(equalTo: artworkView.trailingAnchor),
            peekArtworkView.bottomAnchor.constraint(equalTo: artworkView.bottomAnchor),
        ])
    }

    func setupInfoBlock() {
        titleMarquee.font = .scaled(.title3, size: 21, weight: .bold)
        titleMarquee.textColor = .white
        titleMarquee.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleMarquee.addInteraction(UIContextMenuInteraction(delegate: self))
        titleMarquee.isUserInteractionEnabled = true
        titleMarquee.accessibilityTraits = .button
        titleMarquee.accessibilityIdentifier = "nowplaying.title"
        titleMarquee.accessibilityHint = String(localized: "Shows the album")
        titleMarquee.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(albumNavigationTapped))
        )

        artistAvatarButton.contentMode = .scaleAspectFill
        artistAvatarButton.imageView?.contentMode = .scaleAspectFill
        artistAvatarButton.clipsToBounds = true
        artistAvatarButton.layer.themedCornerRadius = 11
        artistAvatarButton.isHidden = true
        artistAvatarButton.accessibilityLabel = String(localized: "Artist photo")
        artistAvatarButton.accessibilityHint = String(localized: "Shows the artist's albums")
        artistAvatarButton.addAction(UIAction { [weak self] _ in self?.navigateToArtist() }, for: .touchUpInside)
        NSLayoutConstraint.activate([
            artistAvatarButton.widthAnchor.constraint(equalToConstant: 22),
            artistAvatarButton.heightAnchor.constraint(equalToConstant: 22),
        ])

        artistButton.titleLabel?.font = .scaled(.callout, size: 16, weight: .semibold)
        artistButton.titleLabel?.adjustsFontForContentSizeCategory = true
        artistButton.setTitleColor(.white.withAlphaComponent(0.85), for: .normal)
        artistButton.contentHorizontalAlignment = .leading
        artistButton.setContentHuggingPriority(.required, for: .horizontal)
        artistButton.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        artistButton.accessibilityHint = String(localized: "Shows the artist's albums")
        artistButton.addAction(UIAction { [weak self] _ in self?.navigateToArtist() }, for: .touchUpInside)

        dashLabel.text = " — "
        dashLabel.font = .scaled(.callout, size: 16, weight: .regular)
        dashLabel.adjustsFontForContentSizeCategory = true
        dashLabel.textColor = .white.withAlphaComponent(0.55)
        dashLabel.setContentHuggingPriority(.required, for: .horizontal)
        dashLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        albumLabel.font = .scaled(.callout, size: 16, weight: .regular)
        albumLabel.adjustsFontForContentSizeCategory = true
        albumLabel.textColor = .white.withAlphaComponent(0.55)
        albumLabel.lineBreakMode = .byTruncatingTail
        albumLabel.addInteraction(UIContextMenuInteraction(delegate: self))
        albumLabel.isUserInteractionEnabled = true
        albumLabel.isAccessibilityElement = true
        albumLabel.accessibilityTraits = .button
        albumLabel.accessibilityHint = String(localized: "Shows the album")
        albumLabel.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(albumNavigationTapped))
        )

        playingFromLabel.font = .scaled(.caption1, size: 12, weight: .regular)
        playingFromLabel.adjustsFontForContentSizeCategory = true
        playingFromLabel.textColor = .white.withAlphaComponent(0.4)
        playingFromLabel.isHidden = true
        playingFromLabel.isUserInteractionEnabled = true
        playingFromLabel.accessibilityTraits = .button
        playingFromLabel.accessibilityHint = String(localized: "Shows the album")
        playingFromLabel.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(playingFromTapped))
        )
    }

    @objc func albumNavigationTapped() {
        navigateToAlbum()
    }

    /// The song title paired with its quality signature and the love toggle:
    /// title claims the width, the badge and heart hug the trailing edge.
    func makeTitleRow() -> UIStackView {
        loveButton.onToggle = { [weak self] in self?.toggleLove() }

        badgeStrip.axis = .horizontal
        badgeStrip.spacing = 8
        badgeStrip.alignment = .center
        for badge in [qualityBadge, equalizerBadge, songVolumeBadge] { badgeStrip.addArrangedSubview(badge) }
        badgeStrip.setContentHuggingPriority(.required, for: .horizontal)
        badgeStrip.setContentCompressionResistancePriority(.required, for: .horizontal)

        wrappedBadgeLine.axis = .horizontal
        wrappedBadgeLine.alignment = .center
        wrappedBadgeLine.addArrangedSubview(UIView())

        for part in [titleMarquee, badgeStrip, loveButton, makeMoreButton()] { titleRow.addArrangedSubview(part) }
        titleRow.spacing = 8
        titleRow.alignment = .center
        return titleRow
    }

    /// Keeps the title readable in a narrow column, beside many badges or at an
    /// accessibility text size: where the quality, equalizer and volume badges
    /// would leave it too little of the line, they drop to a line of their own
    /// under it instead of squeezing the title into a scroll.
    func placeBadgeStrip() {
        let width = infoBlock.bounds.width
        guard width > 1 else { return }
        let taken = [badgeStrip, loveButton, moreButton].reduce(0) { taken, part in
            taken + part.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width + titleRow.spacing
        }
        let wraps = !AdaptiveLayout.badgesFitBesideTitle(line: width, taken: taken)
            || traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        guard wraps != (badgeStrip.superview === wrappedBadgeLine) else { return }
        badgeStrip.removeFromSuperview()
        if wraps {
            wrappedBadgeLine.insertArrangedSubview(badgeStrip, at: 0)
            infoBlock.insertArrangedSubview(wrappedBadgeLine, at: 1)
        } else {
            wrappedBadgeLine.removeFromSuperview()
            titleRow.insertArrangedSubview(badgeStrip, at: 1)
        }
    }

    /// Shares the line under the title between the artist and the album, whose names a stack cuts as it likes: at a
    /// large text size it left three dots of the artist beside the whole album. The dash stands only between two names.
    func shareNameLine() {
        let avatar: CGFloat = artistAvatarButton.isHidden ? 0 : 29
        let line = infoBlock.bounds.width - avatar
        guard line > 1 else { return }
        let hasBoth = !(albumLabel.text ?? "").isEmpty && !(artistButton.title(for: .normal) ?? "").isEmpty
        let share = hasBoth ? NameLine.share(
            line, dash: dashLabel.intrinsicContentSize.width, artist: artistButton.intrinsicContentSize.width,
            album: albumLabel.intrinsicContentSize.width,
            artistFirst: traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        ) : NameLine(artist: line, showsAlbum: true)
        artistLimit.constant = share.artist.rounded(.up)
        artistLimit.isActive = true
        dashLabel.isHidden = !hasBoth || !share.showsAlbum
        albumLabel.isHidden = !share.showsAlbum
    }

    func toggleLove() {
        guard let track = AudioPlayer.shared.currentTrack else { return }
        let newValue = !LovedTracksService.shared.isLoved(track: track)
        loveButton.setLoved(newValue, animated: true)
        Task { await LovedTracksService.shared.toggleLove(track: track) }
    }

    func refreshTrackSignals() {
        let track = AudioPlayer.shared.currentTrack
        qualityBadge.configure(with: track)
        showVersion(of: track)
        updateSongVolumeBadge()
        updateQueueBadge()
        loveButton.isEnabled = track != nil
        let loved = track.map { LovedTracksService.shared.isLoved(track: $0) } ?? false
        loveButton.setLoved(loved, animated: false)
    }

    /// Re-reads the playing song's versions when the library reports a new
    /// mix, so the chip and the export time appear without a track change.
    @objc func tracksRevised() {
        showVersion(of: AudioPlayer.shared.currentTrack)
    }

    /// Shows which version of the song this is, and has the cover make room when that line comes or goes: the text block it
    /// stands in lays itself out alone, and its last line was cut in two while the cover kept its size.
    private func showVersion(of track: Track?) {
        let wasHidden = versionRow.isHidden
        versionRow.configure(with: track)
        if versionRow.isHidden != wasHidden { view.setNeedsLayout() }
    }

    @objc func lovedTracksDidChange() {
        let track = AudioPlayer.shared.currentTrack
        let loved = track.map { LovedTracksService.shared.isLoved(track: $0) } ?? false
        loveButton.setLoved(loved, animated: false)
    }

    /// The line of the artist and the album. The empty view at its end takes the room the names leave: without it an
    /// artist standing alone, whose button is never wider than its name, would pull the whole player down to that width.
    func makeArtistAlbumRow() -> UIStackView {
        let row = UIStackView(arrangedSubviews: [artistAvatarButton, artistButton, dashLabel, albumLabel, UIView()])
        row.spacing = 0
        row.setCustomSpacing(7, after: artistAvatarButton)
        row.alignment = .center
        return row
    }

    func setupScrubber() {
        scrubber.onScrubBegan = { [weak self] in self?.scrubBegan() }
        scrubber.onScrubChanged = { [weak self] time in self?.scrubChanged(to: time) }
        scrubber.onScrubEnded = { [weak self] time in self?.scrubEnded(at: time) }
        scrubber.onAccessibilityAdjust = { [weak self] time in
            self?.chaseTime = time
            self?.seekToChaseTime()
        }

        let timeFont = UIFontMetrics(forTextStyle: .caption2)
            .scaledFont(for: .monospacedDigitSystemFont(ofSize: 11, weight: .medium), maximumPointSize: 18)
        for label in [currentTimeLabel, remainingTimeLabel] {
            label.font = timeFont
            label.adjustsFontForContentSizeCategory = true
            label.textColor = .white.withAlphaComponent(0.5)
        }
        currentTimeLabel.text = "0:00"
        currentTimeLabel.textAlignment = .left
        remainingTimeLabel.text = "-0:00"
        remainingTimeLabel.textAlignment = .right

        scrubber.setContentCompressionResistancePriority(.init(999), for: .vertical)
        let minimumHeight = scrubber.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        minimumHeight.priority = .init(999)
        minimumHeight.isActive = true
    }

    /// Elapsed time under the start of the scrubber and what is left under its end. Time runs left to right in every
    /// language, so the row keeps that order where the rest of the screen mirrors.
    func makeTimeRow() -> UIStackView {
        let spacer = UIView()
        spacer.isUserInteractionEnabled = false
        let row = UIStackView(arrangedSubviews: [currentTimeLabel, spacer, remainingTimeLabel])
        row.semanticContentAttribute = .playback
        row.isUserInteractionEnabled = false
        return row
    }

    func setupScrubBubble() {
        scrubBubble.backgroundColor = UIColor.white.withAlphaComponent(0.95)
        scrubBubble.layer.themedCornerRadius = 12
        scrubBubble.layer.cornerCurve = .continuous
        scrubBubble.alpha = 0
        scrubBubble.isUserInteractionEnabled = false
        scrubBubbleLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        scrubBubbleLabel.textColor = .black
        scrubBubbleLabel.textAlignment = .center
        scrubBubble.addSubview(scrubBubbleLabel)
        view.addSubview(scrubBubble)
    }
}
