import AppKit
import MidgarCore
import AVFoundation
import AVKit
import Combine

extension NowPlayingViewController {

    /// Lyrics, Behind the Song and the queue open and close on their own, in any combination. The cover and whatever is
    /// open already move over to their new places while the panel comes in from its own side.
    func togglePanel(_ panel: Panel) {
        setPanel(panel, open: !isOpen(panel))
    }

    func isOpen(_ panel: Panel) -> Bool {
        switch panel {
        case .lyrics: lyricsShown
        case .queue: queueShown
        case .notes: notesShown
        }
    }

    func column(of panel: Panel) -> NSView {
        switch panel {
        case .lyrics: lyricsColumn
        case .queue: queueColumn
        case .notes: notesColumn
        }
    }

    /// `pulled` is how far a swipe has carried the panel toward its edge already, and `velocity` how fast it went on.
    func setPanel(_ panel: Panel, open: Bool, pulled: CGFloat = 0, velocity: CGFloat = 0) {
        guard isOpen(panel) != open else { return }
        switch panel {
        case .lyrics:
            lyricsShown = open
            NowPlayingLayout.lyricsShown = open
        case .queue:
            queueShown = open
            NowPlayingLayout.queueShown = open
        case .notes:
            notesShown = open
            NowPlayingLayout.notesShown = open
        }
        moveStage(opening: open ? column(of: panel) : nil, closing: open ? nil : column(of: panel), pulled: pulled) {
            self.setActive(panel, open)
        }
        refreshCapsuleToggles()
        wakeChrome()
    }

    private func setActive(_ panel: Panel, _ active: Bool) {
        switch panel {
        case .lyrics: lyricsPanel.setActive(active)
        case .queue: queuePanel.setActive(active)
        case .notes: notesPanel.setActive(active)
        }
    }

    /// The notes' links open what they point at beside them, or take the person to the artist's page.
    func wireNotesPanel() {
        notesPanel.onOpenLyrics = { [weak self] in
            guard let self, !lyricsShown else { return }
            togglePanel(.lyrics)
        }
        notesPanel.onOpenQueue = { [weak self] in
            guard let self, !queueShown else { return }
            togglePanel(.queue)
        }
        notesPanel.onOpenArtist = { [weak self] name in
            LibraryNavigator.revealArtist(name)
            self?.closeTapped()
        }
    }

    /// Which side each panel occupies is the reader's choice and is remembered,
    /// the way it is on Linux — some people want the lyrics under their eye on
    /// the left, some on the right.
    @objc func swapPanelSides() {
        swapSides.toggle()
        NowPlayingLayout.swapSides = swapSides
        moveStage()
        refreshCapsuleToggles()
    }

    /// Lays the stage out once for its new panels and sends every piece from where it was to where it stands now.
    private func moveStage(opening: NSView? = nil, closing: NSView? = nil, pulled: CGFloat = 0, change: () -> Void = {}) {
        let pieces = stagePieces.filter { !$0.view.isHiddenOrHasHiddenAncestor && $0.view !== closing }
        let before = pieces.map { stage.convert($0.view.bounds, from: $0.view) }
        let sungAt = lyricsPanel.textSize
        settleLeavingColumn()
        opening?.isHidden = false
        change()
        syncStage()
        placeBadge()
        stage.leaving = closing
        stage.needsLayout = true
        stage.layoutSubtreeIfNeeded()
        if let opening { bringIn(opening) }
        if let closing { sendOut(closing, pulled: pulled) }
        guard !PlayerMotion.isReduced, stage.window != nil else { return }
        for (piece, old) in zip(pieces, before) where piece.view !== opening {
            glide(piece, from: old, words: sungAt / lyricsPanel.textSize)
        }
    }

    func syncStage() {
        stage.lyricsOpen = lyricsShown
        stage.notesOpen = notesShown
        stage.queueOpen = queueShown
        stage.isSwapped = swapSides
    }

    /// What moves as the stage changes, and whether it changes its size on the way as well. Everything else is part of
    /// one of these, or stays where it is.
    private var stagePieces: [(view: NSView, scales: Bool)] {
        [(artworkContainer, true), (lyricsColumn, true), (notesColumn, false), (queueColumn, false)]
            + coverLines.map { ($0, false) }
    }

    /// Runs a piece from the place it had to the one layout gave it. The words of the lyrics are set in proportion to
    /// their column, so scaling the column is the same as setting them at every size between.
    private func glide(_ piece: (view: NSView, scales: Bool), from old: NSRect, words: CGFloat) {
        guard let layer = piece.view.layer, let parent = piece.view.superview, old.width > 1, piece.view.bounds.width > 1 else { return }
        let was = parent.convert(old, from: stage), now = piece.view.frame
        let ratio = piece.view === lyricsColumn ? words : piece.scales ? was.width / now.width : 1
        let anchor = layer.anchorPoint
        let isColumn = parent === stage
        let heldY = piece.view === lyricsColumn ? lyricsPanel.anchorLine : now.height * anchor.y
        let dx: CGFloat, dy: CGFloat
        if isColumn {
            let edge = stage.isLeading(piece.view) == (stage.userInterfaceLayoutDirection == .leftToRight)
            dx = (edge || piece.scales ? was.minX - now.minX : was.maxX - now.maxX) + anchor.x * now.width * (ratio - 1)
            dy = (heldY - anchor.y * now.height) * (1 - ratio)
        } else {
            dx = piece.scales
                ? was.minX + anchor.x * was.width - now.minX - anchor.x * now.width : was.midX - now.midX
            dy = piece.scales
                ? was.minY + anchor.y * was.height - now.minY - anchor.y * now.height : was.midY - now.midY
        }
        if abs(dx) > 0.5 || abs(dy) > 0.5 {
            PlayerMotion.settle(layer, "position", from: NSValue(point: NSPoint(x: dx, y: dy)), to: NSValue(point: .zero))
        }
        if abs(ratio - 1) > 0.002 {
            PlayerMotion.settle(layer, "transform.scale", from: ratio - 1, to: 0)
        }
    }

    private func outward(_ column: NSView) -> CGFloat {
        stage.isLeading(column) == (stage.userInterfaceLayoutDirection == .leftToRight) ? -1 : 1
    }

    private func bringIn(_ column: NSView) {
        guard let layer = column.layer, stage.window != nil else { return }
        layer.setAffineTransform(.identity)
        layer.opacity = 1
        PlayerMotion.fade(layer, from: 0, to: 1, duration: 0.3)
        guard !PlayerMotion.isReduced else { return }
        PlayerMotion.settle(layer, "transform.translation.x", from: outward(column) * 72, to: 0)
    }

    /// Lets a panel leave by its own side, carrying on from where a swipe left it, and hides it once it is gone.
    private func sendOut(_ column: NSView, pulled: CGFloat) {
        guard let layer = column.layer, stage.window != nil else {
            settleLeavingColumn()
            return
        }
        let shown = layer.opacity
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak column] in
            MainActor.assumeIsolated {
                guard let self, let column, self.stage.leaving === column else { return }
                self.settleLeavingColumn()
            }
        }
        CATransaction.setDisableActions(true)
        layer.setAffineTransform(.identity)
        layer.opacity = 0
        PlayerMotion.fade(layer, from: shown, to: 0, duration: 0.2)
        if !PlayerMotion.isReduced {
            PlayerMotion.slide(
                layer, "transform.translation.x", from: outward(column) * pulled, to: outward(column) * (pulled + 90), duration: 0.24, timing: .easeOut)
        }
        CATransaction.commit()
    }

    /// Takes the panel that was leaving off the stage at once.
    private func settleLeavingColumn() {
        guard let column = stage.leaving else { return }
        stage.leaving = nil
        column.isHidden = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        column.layer?.opacity = 1
        column.layer?.setAffineTransform(.identity)
        CATransaction.commit()
        stage.needsLayout = true
    }

    /// Fills the closed panels while nobody waits for them, so the first press of their buttons only has to move them.
    func prewarmPanelsSoon() {
        prewarm?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, stage.window != nil, stage.leaving == nil else { return }
            for (column, isShown) in [(lyricsColumn, lyricsShown), (queueColumn, queueShown)] where !isShown {
                column.layer?.opacity = 0
                column.isHidden = false
                if column === queueColumn { queuePanel.catchUp() }
                column.layoutSubtreeIfNeeded()
                column.isHidden = true
                column.layer?.opacity = 1
            }
        }
        prewarm = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func refreshCapsuleToggles() {
        lyricsCapsule.isActiveToggle = lyricsShown
        queueCapsule.isActiveToggle = queueShown
        notesCapsule.isActiveToggle = notesShown
        swapCapsule?.isHidden = !(lyricsShown && (queueShown || notesShown))
    }

    @objc func queueChanged() {
        let upNext = max(0, player.queue.count - player.currentIndex - 1)
        prewarmPanelsSoon()
        queueCapsule.title = upNext > 0 ? String(localized: "Up Next · \(upNext)").dotsKept : String(localized: "Up Next")
    }

    func buildCenterColumn() -> NSView {
        configureArtwork()
        configureLabels()

        let titleRow = NSStackView(views: [titleLabel, badgeContainer, loveButton])
        let albumRow = NSStackView(views: [albumLabel])
        for row in [titleRow, albumRow] {
            row.orientation = .horizontal
            row.spacing = 10
            row.alignment = .centerY
            row.setHuggingPriority(.defaultHigh, for: .horizontal)
        }
        self.titleRow = titleRow
        self.albumRow = albumRow

        let content = NSStackView(views: [artworkContainer, titleRow, versionRow, artistButton, albumRow])
        content.orientation = .vertical
        content.alignment = .centerX
        content.spacing = 10
        content.setCustomSpacing(24, after: artworkContainer)
        content.setCustomSpacing(4, after: titleRow)
        content.setCustomSpacing(6, after: versionRow)
        content.setCustomSpacing(2, after: artistButton)
        content.translatesAutoresizingMaskIntoConstraints = false

        coverLines = [titleRow, versionRow, artistButton, albumRow]
        coverContent = content
        content.wantsLayer = true

        let slot = NSView()
        slot.addSubview(content)
        let artwork = artworkContainer.widthAnchor.constraint(equalToConstant: Self.coverMost)
        artwork.priority = .defaultHigh
        NSLayoutConstraint.activate([
            content.centerXAnchor.constraint(equalTo: slot.centerXAnchor),
            content.centerYAnchor.constraint(equalTo: slot.centerYAnchor),
            content.topAnchor.constraint(greaterThanOrEqualTo: slot.topAnchor),
            content.bottomAnchor.constraint(lessThanOrEqualTo: slot.bottomAnchor),
            content.widthAnchor.constraint(lessThanOrEqualToConstant: Self.coverMost),
            content.widthAnchor.constraint(lessThanOrEqualTo: slot.widthAnchor),
            artwork,
            artworkContainer.widthAnchor.constraint(lessThanOrEqualToConstant: Self.coverMost),
            artworkContainer.widthAnchor.constraint(greaterThanOrEqualToConstant: 170),
            artworkContainer.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor),
            artworkContainer.heightAnchor.constraint(equalTo: artworkContainer.widthAnchor),
            titleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
        ])
        return slot
    }

    /// Keeps the format beside the title while both fit under the cover, and lets it stand by the album where the title
    /// would be cut to make room for it.
    func placeBadge() {
        guard let titleRow, let albumRow, stage.bounds.width > 1, !badgeContainer.isHidden else { return }
        let room = min(stage.coverWidth, Self.coverMost)
        let needed = titleLabel.intrinsicContentSize.width + badgeContainer.fittingSize.width + loveButton.fittingSize.width + 2 * titleRow.spacing
        let home = needed > room ? albumRow : titleRow
        guard badgeContainer.superview !== home else { return }
        (badgeContainer.superview as? NSStackView)?.removeArrangedSubview(badgeContainer)
        badgeContainer.removeFromSuperview()
        home.insertArrangedSubview(badgeContainer, at: 1)
    }

    /// The largest a cover is drawn: past this it only shows its pixels.
    static let coverMost: CGFloat = 640

    /// A panel with nothing around it, its words and rows standing on the backdrop like the title under the cover.
    func buildOpenColumn(_ column: NSView, hosting panel: NSViewController) {
        addChild(panel)
        panel.view.translatesAutoresizingMaskIntoConstraints = false
        column.wantsLayer = true
        column.addSubview(panel.view)
        NSLayoutConstraint.activate([
            panel.view.topAnchor.constraint(equalTo: column.topAnchor),
            panel.view.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            panel.view.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            panel.view.bottomAnchor.constraint(equalTo: column.bottomAnchor),
        ])
    }

    /// A panel on glass, for Behind the Song, whose cards want a sheet under them. Every panel is installed for good,
    /// so a closed one keeps its state, and each is suspended by `setActive` while it is not on the stage.
    func buildColumn(_ column: NSView, hosting panel: NSViewController, title: String) {
        addChild(panel)

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 14, weight: .bold)
        titleLabel.textColor = MacColors.primaryLabel

        let header = NSStackView(views: [titleLabel])
        header.orientation = .horizontal
        header.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 4, right: 16)
        header.keepInsetsAcross()

        panel.view.translatesAutoresizingMaskIntoConstraints = false
        let stack = NSStackView(views: [header, panel.view])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        panel.view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        let glass = MacLiquidGlass.surface(hosting: stack, cornerRadius: 20)
        glass.translatesAutoresizingMaskIntoConstraints = false
        column.wantsLayer = true
        column.addSubview(glass)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: column.topAnchor, constant: 4),
            glass.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            glass.bottomAnchor.constraint(equalTo: column.bottomAnchor, constant: -4),
        ])
    }

    func configureArtwork() {
        artworkContainer.wantsLayer = true
        artworkContainer.shapeAsCover(radius: 14)
        artworkContainer.layer?.cornerCurve = .continuous
        artworkContainer.layer?.masksToBounds = true
        artworkContainer.layer?.addSublayer(artworkPlaceholder)
        artworkContainer.translatesAutoresizingMaskIntoConstraints = false
        artworkView.imageScaling = .scaleProportionallyUpOrDown
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        coverOverlay.translatesAutoresizingMaskIntoConstraints = false
        for layer in [artworkView, coverOverlay] {
            artworkContainer.addSubview(layer)
            NSLayoutConstraint.activate([
                layer.topAnchor.constraint(equalTo: artworkContainer.topAnchor),
                layer.leadingAnchor.constraint(equalTo: artworkContainer.leadingAnchor),
                layer.trailingAnchor.constraint(equalTo: artworkContainer.trailingAnchor),
                layer.bottomAnchor.constraint(equalTo: artworkContainer.bottomAnchor),
            ])
        }
        configureCoverOverlay()
    }

    /// A click on the cover plays and pauses. The pencil, a dropped picture and the menu change the cover of its album.
    private func configureCoverOverlay() {
        coverOverlay.onClick = { [weak self] in self?.togglePlayPause() }
        coverOverlay.onEdit = { [weak self] in self?.editArtwork() }
        coverOverlay.onDrop = { [weak self] picture in self?.editArtwork(startingWith: picture) }
        coverOverlay.onMenu = { [weak coverOverlay] in MacTrackMenuFactory.playingSongMenu(anchor: coverOverlay) }
    }

    private func editArtwork(startingWith picture: ArtworkInput? = nil) {
        guard let track = player.currentTrack else { return }
        MacArtworkEditor.present(forAlbumOf: track, initial: picture, from: view.window)
    }
}
