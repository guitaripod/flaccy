import AVFoundation
import MidgarCore
import AVKit
import Combine
import UIKit

extension NowPlayingViewController {

    /// Picks the arrangement for the room this view has and for the fold, if
    /// one runs across it, then re-applies it only when something changed.
    func updateLayoutModeIfNeeded() {
        let size = view.bounds.size
        guard size.width > 1, size.height > 1 else { return }
        let focus = AdaptiveLayout.usesFocusArrangement(isSpread: isFocused, showsArtwork: centerState == .artwork)
            ? AdaptiveLayout.splitGeometry(width: size.width, division: view.divisionRegionFrame)
            : nil
        let desired = AdaptiveLayout.playerLayout(
            size: size, horizontalFold: view.activeHorizontalFold, focus: focus, hasFold: view.divisionRegionFrame != nil
        )
        let controlsSide = view.reachableControlsSide(otherwise: .trailing)
        let artworkShare = AdaptiveLayout.portraitArtworkShare(
            size: size, isColumnPane: isColumnPane, hasFold: view.divisionRegionFrame != nil
        )
        let split = desired == .landscape ? AdaptiveLayout.landscapeSplit(size: size) : nil
        let splitKindChanged = split?.isSideColumn != appliedLandscapeSplit?.isSideColumn
        if desired != layoutMode
            || (desired == .landscape && (controlsSide != landscapeControlsSide || splitKindChanged))
            || (desired == .portrait && artworkShare != appliedArtworkShare) {
            appliedArtworkShare = artworkShare
            MidgarLog.debug("Now Playing layout \(desired) for \(size), fold \(String(describing: view.activeHorizontalFold)), controls \(controlsSide)", category: .ui)
            layoutMode = desired
            landscapeControlsSide = controlsSide
            switch desired {
            case .laptop(let top, let bottom): activateLayoutMode(desired, foldTop: top, foldBottom: bottom)
            default: activateLayoutMode(desired, foldTop: nil, foldBottom: nil)
            }
            view.setNeedsLayout()
        } else if case .sideColumn(let width) = split, let column = landscapeControlsWidth, column.constant != width {
            column.constant = width
            appliedLandscapeSplit = split
            view.setNeedsLayout()
        } else if usesCompactControls(in: layoutMode) != compactControlsApplied {
            applyControlFit(for: layoutMode)
        }
        syncLaptopCompanions()
    }

    /// Portrait is the single column. Landscape puts the artwork and title in
    /// a left column and every control in a right column. Laptop keeps the
    /// column but ends the media region at the fold and starts the controls
    /// below it, with lyrics beside the artwork and the queue above the
    /// controls: the same controls in every pose, arranged around the hinge.
    /// Focus gives the artwork one page of the window and the lyrics or queue
    /// the other, both inside the centre box so each page keeps its touches.
    func activateLayoutMode(_ mode: AdaptiveLayout.PlayerLayout, foldTop: CGFloat?, foldBottom: CGFloat?) {
        NSLayoutConstraint.deactivate(modeConstraints)
        let safe = view.safeAreaLayoutGuide
        var constraints: [NSLayoutConstraint] = []
        laptopFoldTopConstraint = nil
        laptopFoldBottomConstraint = nil
        artworkGroupTrailing.isActive = true
        artworkGroupTop.isActive = mode != .landscape
        placeCompactHeader()
        placeInfoBlock(inControls: mode == .landscape)
        placeSecondaryControls(withArtwork: isFocusMode(mode))
        infoBlock.isHidden = mode == .landscape && pagesNameTheSong && centerState != .artwork
        placeSkips(for: mode)
        portraitMediaTop = nil
        switch mode {
        case .portrait:
            let mediaTop = centerContainer.topAnchor.constraint(equalTo: safe.topAnchor, constant: Self.portraitMediaInset)
            portraitMediaTop = mediaTop
            let coverCap = artworkContainer.heightAnchor.constraint(lessThanOrEqualToConstant: view.bounds.height)
            portraitCoverCap = coverCap
            constraints = [
                mediaTop,
                coverCap,
                centerContainer.leadingAnchor.constraint(equalTo: portraitColumn.leadingAnchor),
                centerContainer.trailingAnchor.constraint(equalTo: portraitColumn.trailingAnchor),
                centerContainer.bottomAnchor.constraint(
                    equalTo: bottomControls.topAnchor, constant: -Self.portraitControlsTopGap
                ),
                bottomControls.leadingAnchor.constraint(equalTo: portraitColumn.leadingAnchor),
                bottomControls.trailingAnchor.constraint(equalTo: portraitColumn.trailingAnchor),
                bottomControls.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -Self.portraitControlsBottomInset),
                artworkContainer.heightAnchor.constraint(
                    lessThanOrEqualTo: view.heightAnchor,
                    multiplier: AdaptiveLayout.portraitArtworkShare(
                        size: view.bounds.size, isColumnPane: isColumnPane, hasFold: view.divisionRegionFrame != nil
                    )
                ),
                stateContentContainer.leadingAnchor.constraint(equalTo: portraitColumn.leadingAnchor, constant: -columnMargin),
                stateContentContainer.trailingAnchor.constraint(equalTo: portraitColumn.trailingAnchor, constant: columnMargin),
                stateContentContainer.topAnchor.constraint(equalTo: compactHeader.bottomAnchor, constant: 10),
                stateContentContainer.bottomAnchor.constraint(
                    equalTo: pagesTakeColumn ? view.bottomAnchor : centerContainer.bottomAnchor
                ),
            ] + columnQueueStrip()
        case .landscape:
            let controlsFillRegion = bottomControls.widthAnchor.constraint(equalTo: landscapeControlsRegion.widthAnchor)
            controlsFillRegion.priority = .init(999)
            let controlsCentered = bottomControls.centerYAnchor.constraint(equalTo: safe.centerYAnchor)
            controlsCentered.priority = .defaultHigh
            constraints = [
                centerContainer.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
                centerContainer.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -12),
            ] + landscapeSides(in: safe) + [
                bottomControls.centerXAnchor.constraint(equalTo: landscapeControlsRegion.centerXAnchor),
                bottomControls.widthAnchor.constraint(lessThanOrEqualToConstant: AdaptiveLayout.playerControlsMaximumWidth),
                controlsFillRegion,
                controlsCentered,
                bottomControls.topAnchor.constraint(greaterThanOrEqualTo: safe.topAnchor, constant: Self.landscapeControlsTop),
                bottomControls.bottomAnchor.constraint(lessThanOrEqualTo: safe.bottomAnchor, constant: -Self.landscapeControlsFoot),
                artworkContainer.heightAnchor.constraint(lessThanOrEqualTo: view.heightAnchor, multiplier: 0.72),
                artworkGroup.centerYAnchor.constraint(equalTo: centerContainer.centerYAnchor),
                artworkGroup.topAnchor.constraint(greaterThanOrEqualTo: centerContainer.topAnchor),
                stateContentContainer.leadingAnchor.constraint(equalTo: centerContainer.leadingAnchor),
                stateContentContainer.trailingAnchor.constraint(equalTo: centerContainer.trailingAnchor),
                pagesNameTheSong
                    ? stateContentContainer.topAnchor.constraint(equalTo: compactHeader.bottomAnchor, constant: 10)
                    : stateContentContainer.topAnchor.constraint(equalTo: centerContainer.topAnchor),
                stateContentContainer.bottomAnchor.constraint(equalTo: centerContainer.bottomAnchor),
            ]
        case .laptop:
            let mediaBottom = centerContainer.bottomAnchor.constraint(equalTo: view.topAnchor, constant: (foldTop ?? 0) - 12)
            let queueTop = laptopQueueHost.topAnchor.constraint(equalTo: view.topAnchor, constant: (foldBottom ?? 0) + 10)
            queueTop.priority = .defaultHigh
            laptopFoldTopConstraint = mediaBottom
            laptopFoldBottomConstraint = queueTop
            artworkGroupTrailing.isActive = false
            constraints = [
                centerContainer.topAnchor.constraint(equalTo: safe.topAnchor, constant: 16),
                centerContainer.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 28),
                centerContainer.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -28),
                mediaBottom,
                artworkGroup.trailingAnchor.constraint(equalTo: centerContainer.centerXAnchor, constant: -10),
                bottomControls.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 28),
                bottomControls.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -28),
                bottomControls.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -8),
                artworkContainer.heightAnchor.constraint(lessThanOrEqualTo: centerContainer.heightAnchor, constant: -120),
                stateContentContainer.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
                stateContentContainer.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
                stateContentContainer.topAnchor.constraint(equalTo: compactHeader.bottomAnchor, constant: 10),
                stateContentContainer.bottomAnchor.constraint(equalTo: centerContainer.bottomAnchor),
                laptopLyricsHost.topAnchor.constraint(equalTo: centerContainer.topAnchor),
                laptopLyricsHost.bottomAnchor.constraint(equalTo: centerContainer.bottomAnchor),
                laptopLyricsHost.leadingAnchor.constraint(equalTo: centerContainer.centerXAnchor, constant: 10),
                laptopLyricsHost.trailingAnchor.constraint(equalTo: centerContainer.trailingAnchor),
                laptopQueueHost.leadingAnchor.constraint(equalTo: bottomControls.leadingAnchor),
                laptopQueueHost.trailingAnchor.constraint(equalTo: bottomControls.trailingAnchor),
                laptopQueueHost.bottomAnchor.constraint(equalTo: bottomControls.topAnchor, constant: -10),
                laptopQueueHost.heightAnchor.constraint(greaterThanOrEqualToConstant: 0),
                queueTop,
            ]
        case .focus(let geometry):
            let focusMediaTop = centerContainer.topAnchor.constraint(equalTo: safe.topAnchor, constant: mediaInset)
            portraitMediaTop = focusMediaTop
            let columnGap = geometry.secondaryLeading - geometry.primaryWidth + 12
            artworkGroupTrailing.isActive = false
            constraints = [
                focusLeftColumn.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                focusLeftColumn.widthAnchor.constraint(equalToConstant: geometry.primaryWidth - 12),
                focusLeftColumn.topAnchor.constraint(equalTo: view.topAnchor),
                focusLeftColumn.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                focusRightColumn.leadingAnchor.constraint(equalTo: focusLeftColumn.trailingAnchor, constant: columnGap),
                focusRightColumn.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -24),
                focusRightColumn.topAnchor.constraint(equalTo: view.topAnchor),
                focusRightColumn.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                focusMediaTop,
                centerContainer.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 28),
                centerContainer.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
                centerContainer.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -24),
                artworkGroup.trailingAnchor.constraint(equalTo: focusLeftColumn.trailingAnchor),
                artworkContainer.heightAnchor.constraint(lessThanOrEqualTo: centerContainer.heightAnchor, constant: -120),
                bottomControls.leadingAnchor.constraint(equalTo: focusRightColumn.leadingAnchor),
                bottomControls.trailingAnchor.constraint(equalTo: focusRightColumn.trailingAnchor),
                bottomControls.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -16),
                stateContentContainer.leadingAnchor.constraint(equalTo: focusRightColumn.leadingAnchor),
                stateContentContainer.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
                stateContentContainer.topAnchor.constraint(equalTo: centerContainer.topAnchor),
                stateContentContainer.bottomAnchor.constraint(equalTo: bottomControls.topAnchor, constant: -12),
            ]
        }
        applyControlFit(for: mode)
        NSLayoutConstraint.activate(constraints)
        modeConstraints = constraints
        refreshCenterVisibility()
        if hasAppliedInitialState { setupAccessibilityOrder() }
    }

    /// Whether the controls have stepped aside for Behind the Song, which then has the whole player under the compact
    /// header, with play and pause kept in the header.
    var controlsStepAside: Bool {
        centerState == .notes && pagesTakeColumn
    }

    /// Shows every control, or hides them for Behind the Song, along with the header's own play and pause, without
    /// animating.
    func applyControlsStepAside(_ aside: Bool) {
        drawControls(at: 0, handle: 0)
        wakeArea.isHidden = true
        bottomControls.isUserInteractionEnabled = !aside
        bottomControls.accessibilityElementsHidden = aside
        guard aside else { return }
        bottomControls.layer.opacity = 0
        bottomControls.transform = CGAffineTransform(translationX: 0, y: Self.controlsStepAsideDrop)
        compactPlayButton.alpha = 1
        compactChevron.alpha = 0
        followControls()
    }

    /// How far the controls sink as they step aside for Behind the Song.
    static let controlsStepAsideDrop: CGFloat = 36

    static let portraitMediaInset: CGFloat = 24
    /// The room under the action row in portrait: enough that the capsules sit
    /// clear of the home indicator's band instead of reading as part of it.
    static let portraitControlsBottomInset: CGFloat = 24
    /// How hard the single column's cover holds the width of the column. It sits
    /// under the cap that gives it away to the title block and the controls
    /// (`applyCoverRoom`), so that cap never has to break the column itself,
    /// and well above the hugging of the rows around it, so a cover with room
    /// keeps the column's width.
    static let portraitArtworkWidthPriority: UILayoutPriority = .init(998)
    /// The gap between the title block and the controls.
    static let portraitControlsTopGap: CGFloat = 14
    /// The room the column's strip of what plays next takes above the
    /// controls, gaps included.
    static let columnQueueRoom: CGFloat = 18 + 12
    /// The tallest a row of the player's own pieces is ever drawn at; a
    /// control answering more than this is answering with no height it means.
    static let tallestRow: CGFloat = 200

    /// What plays next, between the title and the controls, only in the Now
    /// Playing column that can list it: a phone's single column never shows
    /// that strip, and its gaps used to take the room from the cover anyway.
    private func columnQueueStrip() -> [NSLayoutConstraint] {
        guard isColumnPane else { return [] }
        return [
            laptopQueueHost.leadingAnchor.constraint(equalTo: bottomControls.leadingAnchor),
            laptopQueueHost.trailingAnchor.constraint(equalTo: bottomControls.trailingAnchor),
            laptopQueueHost.topAnchor.constraint(equalTo: artworkGroup.bottomAnchor, constant: 18),
            laptopQueueHost.bottomAnchor.constraint(equalTo: bottomControls.topAnchor, constant: -12),
        ]
    }

    /// A column spread over the window keeps its way back in the top corner, so
    /// the cover and the lyrics' own buttons start below it.
    static let spreadColumnMediaInset: CGFloat = 60

    /// Where the cover's group starts below the safe area in the portrait and
    /// focus arrangements.
    var mediaInset: CGFloat {
        isPaneMode && paneStyle == .column && isFocusLayout ? Self.spreadColumnMediaInset : Self.portraitMediaInset
    }

    /// Puts the controls against the side of the window the person's thumb
    /// reaches (the screen edge a shared window lies against, the trailing side
    /// otherwise). A short window keeps the phone's proportions; a taller one
    /// gives the controls a column no wider than they read well and the cover
    /// can spare (`AdaptiveLayout.landscapeSplit`), so on a whole landscape
    /// iPad play and skip sit within a thumb's reach of the edge rather than in
    /// the middle of the screen. The cover, the lyrics or the queue take the
    /// rest of the width.
    private func landscapeSides(in safe: UILayoutGuide) -> [NSLayoutConstraint] {
        let split = AdaptiveLayout.landscapeSplit(size: view.bounds.size)
        appliedLandscapeSplit = split
        landscapeControlsWidth = nil
        landscapeCentreShare = nil
        let width: [NSLayoutConstraint]
        switch split {
        case .proportional:
            let share = landscapeShare(in: safe)
            landscapeCentreShare = share
            width = [share]
        case .sideColumn(let controlsWidth):
            let preferredWidth = landscapeControlsRegion.widthAnchor.constraint(equalToConstant: controlsWidth)
            preferredWidth.priority = .defaultHigh
            landscapeControlsWidth = preferredWidth
            width = [
                preferredWidth,
                landscapeControlsRegion.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, multiplier: 0.6),
            ]
        }
        guard landscapeControlsSide == .leading else {
            return width + [
                centerContainer.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 28),
                landscapeControlsRegion.leadingAnchor.constraint(equalTo: centerContainer.trailingAnchor, constant: 28),
                landscapeControlsRegion.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -28),
            ]
        }
        return width + [
            centerContainer.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -28),
            landscapeControlsRegion.trailingAnchor.constraint(equalTo: centerContainer.leadingAnchor, constant: -28),
            landscapeControlsRegion.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 28),
        ]
    }

    private func landscapeShare(in safe: UILayoutGuide) -> NSLayoutConstraint {
        centerContainer.widthAnchor.constraint(equalTo: safe.widthAnchor, multiplier: centerState == .artwork ? 0.36 : Self.landscapePageShare)
    }

    /// Takes both 15-second skips away where a page leaves the controls no room for five buttons, as on the iPhone Duo's cover
    /// screen on its side: squeezed, the row dropped the one back and pressed the one forward against Next. The scrubber
    /// over them still goes anywhere in the song.
    func placeSkips(for mode: AdaptiveLayout.PlayerLayout) {
        let sideMargins: CGFloat = 28 * 3
        let besidePage = view.safeAreaLayoutGuide.layoutFrame.width * (1 - Self.landscapePageShare) - sideMargins
        let hides = mode == .landscape && centerState != .artwork && pagesNameTheSong && besidePage < Self.fullTransportWidth
        for skip in [skipBackButton, skipForwardButton] where skip.isHidden != hides { skip.isHidden = hides }
    }

    /// The narrowest the five transport buttons stand apart in.
    private static let fullTransportWidth: CGFloat = 270
    private static let landscapePageShare: CGFloat = 0.5

    /// On a phone on its side a page takes more of the width than the cover does and the title leaves the controls for the
    /// header, both with the crossfade. Nothing moves on an iPad.
    func followCentreInLandscape() {
        guard let share = landscapeCentreShare else { return }
        let next = landscapeShare(in: view.safeAreaLayoutGuide)
        share.isActive = false
        next.isActive = true
        modeConstraints = modeConstraints.filter { $0 !== share } + [next]
        landscapeCentreShare = next
        let hideInfoBlock = { [self] in
            let hides = centerState != .artwork
            if infoBlock.isHidden != hides { infoBlock.isHidden = hides }
            placeSkips(for: layoutMode)
        }
        guard hasAppliedInitialState, pagesAreAwake, !UIAccessibility.isReduceMotionEnabled else {
            hideInfoBlock()
            return
        }
        UIViewPropertyAnimator(duration: Self.crossfade, dampingRatio: 0.84) { [self] in
            hideInfoBlock()
            view.layoutIfNeeded()
        }.startAnimation()
    }

    /// Gives the cover of the single column the room the title block and the
    /// controls leave it, so those keep the height their content asks for.
    /// With the cover at its full column width and all three lines of the
    /// title block, a tall phone had nothing left for the action row: the
    /// stack came out shorter than its rows and the action row collapsed to
    /// nothing, its capsules drawn 44 pt under the controls into the home
    /// indicator's band where no touch reached them (seen once the track had
    /// filled the title block in, and again after a turn to the side and
    /// back). The pieces are measured from their own content, not from the
    /// frames they came out with, which are the ones being corrected.
    func applyCoverRoom() {
        guard let cap = portraitCoverCap, layoutMode == .portrait else { return }
        let frame = view.safeAreaLayoutGuide.layoutFrame
        let controls = naturalHeight(of: bottomControls)
        let title = naturalHeight(of: infoBlock) + playingFromReserve
        let strip = isColumnPane ? Self.columnQueueRoom : 0
        let room = frame.height
            - (portraitMediaTop?.constant ?? mediaInset)
            - artworkGroup.spacing
            - title
            - Self.portraitControlsTopGap
            - controls
            - Self.portraitControlsBottomInset
            - strip
        let capHeight = max(room, 0)
        guard abs(cap.constant - capHeight) > 0.5 else { return }
        MidgarLog.debug(
            "Now Playing cover may take \(Int(capHeight))pt of \(Int(frame.height)): title block "
                + "\(Int(title)), controls \(Int(controls)), strip \(Int(strip))",
            category: .ui
        )
        cap.constant = capHeight
        view.setNeedsLayout()
    }

    /// Closes the gaps between the controls of a phone on its side, and between the lines of the title over them, by what
    /// its height lacks. A column too tall for the screen takes all of that from its last row otherwise: on an iPhone XS the
    /// action row came out half as tall as its buttons, which then hung out of it and took no touch on their lower half.
    func applyControlRoom() {
        guard layoutMode == .landscape else { return }
        let rows = bottomControls.arrangedSubviews.filter { !$0.isHidden }
        let lines = infoBlock.isHidden ? 0 : infoBlock.arrangedSubviews.filter { !$0.isHidden }.count - 1
        let gaps = rows.dropLast().reduce(CGFloat.zero) { $0 + gap(after: $1, in: bottomControls) } / controlGapShare
            + CGFloat(max(lines, 0)) * Self.titleLinesGive
        let room = view.safeAreaLayoutGuide.layoutFrame.height - Self.landscapeControlsTop - Self.landscapeControlsFoot
        let share = AdaptiveLayout.gapShare(
            rows: naturalHeight(of: bottomControls) - gaps * controlGapShare, gaps: gaps, room: room
        )
        guard abs(share - controlGapShare) > 0.005 else { return }
        controlGapShare = share
        applyControlSpacing(compact: usesCompactControls(in: layoutMode))
        view.setNeedsLayout()
    }

    private static let landscapeControlsTop: CGFloat = 12
    private static let landscapeControlsFoot: CGFloat = 8
    private static let titleLineGap: CGFloat = 4
    /// How much closer the lines of the title may come: the buttons beside the first and around the artist are taller than
    /// what they show, so the lines stand well apart even when those overlap.
    private static let titleLinesGive: CGFloat = 12

    /// The height `view` asks for when nothing is squeezing it: a stack's
    /// visible rows one above the other with the spacing between them, the
    /// tallest of them side by side, and a control's own height. UIKit's own
    /// fitting size cannot be asked instead — it answers with the height the
    /// view has been squeezed into, which is the very squeeze being undone.
    func naturalHeight(of view: UIView) -> CGFloat {
        guard !view.isHidden else { return 0 }
        guard let stack = view as? UIStackView else { return leafHeight(of: view) }
        let rows = stack.arrangedSubviews.filter { !$0.isHidden }
        guard !rows.isEmpty else { return 0 }
        guard stack.axis == .vertical else {
            return rows.map { naturalHeight(of: $0) }.max() ?? 0
        }
        let heights = rows.map { naturalHeight(of: $0) }
        let spacings = rows.dropLast().reduce(CGFloat.zero) { $0 + gap(after: $1, in: stack) }
        return heights.reduce(0, +) + spacings
    }

    /// The height a control keeps for itself: the touch target its own
    /// constraints hold it to, or the size its content gives it. A button whose
    /// image has not been set yet answers an unbounded intrinsic size, so
    /// anything beyond `tallestRow` is taken as no height at all.
    private func leafHeight(of view: UIView) -> CGFloat {
        let own = view.constraints.filter { $0.firstAttribute == .height && $0.secondItem == nil }
        let fixed = own.filter { $0.relation == .equal && $0.constant > 0 && $0.constant < Self.tallestRow }
            .map(\.constant).max() ?? 0
        let minimum = own.filter { $0.relation == .greaterThanOrEqual }.map(\.constant).max() ?? 0
        let intrinsic = view.intrinsicContentSize.height
        let content = intrinsic > 0 && intrinsic < Self.tallestRow ? intrinsic : 0
        return max(minimum, fixed, content)
    }

    /// The space a stack keeps after one of its rows: a stack answers a row
    /// with no custom spacing of its own with an unbounded one on iOS 27, so
    /// anything outside a spacing's range falls back to the stack's own.
    private func gap(after row: UIView, in stack: UIStackView) -> CGFloat {
        let custom = stack.customSpacing(after: row)
        return custom.isFinite && custom >= 0 && custom < 1_000 ? custom : stack.spacing
    }

    /// The line "Playing from …" takes when the track names an album: kept for
    /// it before the track says so, so the line is never drawn clipped into a
    /// sliver while the title block settles.
    private var playingFromReserve: CGFloat {
        playingFromLabel.isHidden ? ceil(playingFromLabel.font.lineHeight) : 0
    }

    /// Lets the cover of the iPhone Duo's Now Playing half rise beside the
    /// status cluster in its top corner instead of under the whole band that
    /// cluster reserves, sliding sideways just enough to clear it. The system
    /// reports the cluster as an occlusion only after a layout pass and may
    /// change it at any time, so this is read again on every pass.
    func applyMediaClearance() {
        let clearance = currentMediaClearance()
        let top = mediaInset - clearance.rise
        var changed = false
        if let mediaTop = portraitMediaTop, mediaTop.constant != top {
            mediaTop.constant = top
            changed = true
        }
        if artworkLeadingRoom?.constant != clearance.leading {
            artworkLeadingRoom?.constant = clearance.leading
            changed = true
        }
        if artworkTrailingRoom?.constant != -clearance.trailing {
            artworkTrailingRoom?.constant = -clearance.trailing
            changed = true
        }
        guard changed else { return }
        MidgarLog.debug("Now Playing cover clearance \(clearance) in \(view.bounds.size)", category: .ui)
        view.setNeedsLayout()
    }

    private func currentMediaClearance() -> AdaptiveLayout.MediaClearance {
        let showsCover = (layoutMode == .portrait && centerState == .artwork) || isFocusLayout
        guard isPaneMode, paneStyle == .halves, showsCover else { return .none }
        let column = isFocusLayout
            ? artworkGroup.convert(artworkGroup.bounds, to: view)
            : portraitColumn.layoutFrame
        guard column.width > 0 else { return .none }
        return AdaptiveLayout.mediaClearance(
            column: column.minX...column.maxX, safeTop: view.safeAreaInsets.top, occlusions: view.activeOcclusionFrames
        )
    }

    /// In focus the volume row and the action row close the cover's page under
    /// the title, so lyrics or the queue have the facing page down to the
    /// scrubber and transport; everywhere else they close the controls.
    func placeSecondaryControls(withArtwork: Bool) {
        let rows: [UIView] = [volumeRowView, actionRowContainer]
        guard withArtwork != (volumeRowView.superview === artworkGroup) else { return }
        actionRowEditor?.endEditing()
        for row in rows { row.removeFromSuperview() }
        if withArtwork {
            for row in rows { artworkGroup.addArrangedSubview(row) }
            artworkGroup.setCustomSpacing(Self.focusSecondarySpacing, after: infoBlock)
            artworkGroup.setCustomSpacing(Self.focusSecondarySpacing, after: volumeRowView)
        } else {
            for row in rows { bottomControls.addArrangedSubview(row) }
        }
    }

    static let focusSecondarySpacing: CGFloat = 18

    /// Landscape gives the artwork a column to itself, so the title block moves
    /// to the top of the controls column; every other pose keeps it under the
    /// artwork.
    func placeInfoBlock(inControls: Bool) {
        let inControlsNow = infoBlock.superview === bottomControls
        guard inControls != inControlsNow else { return }
        infoBlock.removeFromSuperview()
        if inControls {
            bottomControls.insertArrangedSubview(infoBlock, at: 0)
        } else {
            artworkGroup.insertArrangedSubview(infoBlock, at: 1)
        }
    }

    func isFocusMode(_ mode: AdaptiveLayout.PlayerLayout) -> Bool {
        if case .focus = mode { return true }
        return false
    }

    var isFocusLayout: Bool { isFocusMode(layoutMode) }

    /// Whether a page stands under a header with the song in it. An iPad on its side has room for the title with the
    /// controls whatever is beside them, so there the page has the whole height.
    var pagesNameTheSong: Bool {
        guard layoutMode == .landscape, case .sideColumn = AdaptiveLayout.landscapeSplit(size: view.bounds.size) else { return true }
        return false
    }

    /// Re-applies which center pieces show for the current state and pose
    /// without animating: in focus the artwork stays on the left whatever the
    /// state, and lyrics or the queue fill the right half.
    func refreshCenterVisibility() {
        settleMovesAtOnce()
        applyControlsPose()
        laptopQueueHost.alpha = 1
        let showsArtwork = centerState == .artwork
        let keepsArtwork = showsArtwork || isFocusLayout
        coverPart.stir()
        artworkGroup.alpha = keepsArtwork ? 1 : 0
        artworkGroup.transform = .identity
        compactHeader.alpha = keepsArtwork || !pagesNameTheSong ? 0 : 1
        stateContentContainer.alpha = showsArtwork ? 0 : 1
        stateContentContainer.transform = .identity
        artworkGroup.isUserInteractionEnabled = keepsArtwork
        compactHeader.isUserInteractionEnabled = !keepsArtwork && pagesNameTheSong
        stateContentContainer.isUserInteractionEnabled = !showsArtwork
        stateContentContainer.accessibilityElementsHidden = showsArtwork
    }

    func isLaptop(_ mode: AdaptiveLayout.PlayerLayout) -> Bool {
        if case .laptop = mode { return true }
        return false
    }

    /// Tightens the control column in the laptop pose so the queue fits above
    /// it, and restores the roomier spacing everywhere else.
    func applyControlSpacing(compact: Bool) {
        infoBlock.spacing = Self.titleLineGap - Self.titleLinesGive * (1 - controlGapShare)
        bottomControls.spacing = (compact ? 12 : 22) * controlGapShare
        bottomControls.setCustomSpacing((compact ? 14 : 28) * controlGapShare, after: transportStack)
        if infoBlock.superview === bottomControls {
            bottomControls.setCustomSpacing(14 * controlGapShare, after: infoBlock)
        }
        if volumeRowView.superview === bottomControls {
            bottomControls.setCustomSpacing((compact ? 18 : 34) * controlGapShare, after: volumeRowView)
        }
    }

    /// Narrows the margins and the cover of an iPad's Now Playing column, and
    /// lets the cover give way before the controls do, so the column still
    /// fits a short window (an iPad mini on its side); restores all three
    /// everywhere else.
    func fitColumnPane() {
        portraitColumnFill?.constant = -2 * columnMargin
        if layoutMode == .portrait {
            activateLayoutMode(.portrait, foldTop: nil, foldBottom: nil)
        } else {
            applyControlFit(for: layoutMode)
        }
    }

    /// Whether the controls take their tight spacing and the cover gives way before them: the
    /// laptop and focus poses, an iPad's column, an accessibility text size, and any player too
    /// short for the roomy column, such as an iPhone SE, Display Zoom, or any iPhone on its side.
    func usesCompactControls(in mode: AdaptiveLayout.PlayerLayout) -> Bool {
        if isLaptop(mode) || isFocusMode(mode) || isColumnPane { return true }
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory { return true }
        switch mode {
        case .portrait:
            return view.bounds.height < AdaptiveLayout.playerRoomyPortraitMinimumHeight
                || view.bounds.width < AdaptiveLayout.playerRoomyPortraitMinimumWidth
        case .landscape: return view.bounds.height < AdaptiveLayout.playerRoomyLandscapeMinimumHeight
        default: return false
        }
    }

    /// Spaces the controls for the room `mode` has and lets a compact player's cover shrink
    /// before the title, the badges and the controls are squeezed: at its usual priority the
    /// cover kept its full width on a short screen and pushed the action row off the bottom.
    func applyControlFit(for mode: AdaptiveLayout.PlayerLayout) {
        let compact = usesCompactControls(in: mode)
        compactControlsApplied = compact
        if mode != .landscape { controlGapShare = 1 }
        artworkPreferredWidth?.priority = mode == .portrait
            ? Self.portraitArtworkWidthPriority
            : (compact ? .init(740) : .init(999))
        applyControlSpacing(compact: compact)
    }

    /// In the iPad's column the header stands in line with the column's own two buttons and ends before them, or its play
    /// button lies under theirs.
    private func placeCompactHeader() {
        compactHeaderTop.constant = isColumnPane ? -Self.portraitMediaInset : 0
        compactHeaderTrailing.constant = isColumnPane ? columnMargin - Self.columnButtonsRoom : 0
    }

    /// How much of the column's top corner its own buttons take, with a gap before them.
    private static let columnButtonsRoom: CGFloat = 12 + 2 * 36 + 8 + 10

    var columnMargin: CGFloat {
        isColumnPane ? 20 : 28
    }

    /// True while this player is an iPad's Now Playing column: a narrow, tall
    /// pane that tightens its controls and lists what plays next under the
    /// title. A column spread over the window is a whole-window player.
    var isColumnPane: Bool {
        isPaneMode && paneStyle == .column && !isFocused
    }

    var isLaptopLayout: Bool {
        if case .laptop = layoutMode { return true }
        return false
    }

    /// Shows the companions the laptop pose adds to the artwork state (lyrics
    /// beside the cover, what plays next above the controls) and tears them
    /// down in every other pose so nothing observes the player for no reason.
    /// A pane tall enough to leave room under the title (an iPad's Now Playing
    /// column) shows what plays next there too. Either strip lists Up Next
    /// alone; the whole queue, history included, is a tap on the queue button.
    func syncLaptopCompanions() {
        let queueRoom = bottomControls.frame.minY - 10 - (laptopQueueHost.frame.minY)
        let showsLyrics = isLaptopLayout && centerState == .artwork && AudioPlayer.shared.currentTrack != nil
        let showsPaneQueue = isColumnPane && layoutMode == .portrait && centerState == .artwork
            && queueRoom >= AdaptiveLayout.paneQueueMinimumHeight
        let showsQueue = (isLaptopLayout && centerState != .queue && queueRoom >= 96) || showsPaneQueue
        setCompanion(
            laptopLyricsHost, visible: showsLyrics, current: laptopLyricsChild,
            make: {
                guard let track = AudioPlayer.shared.currentTrack else { return nil }
                return LyricsViewController(track: track.title, artist: track.artist, album: track.albumTitle)
            },
            store: { [weak self] in self?.laptopLyricsChild = $0 as? LyricsViewController }
        )
        setCompanion(
            laptopQueueHost, visible: showsQueue, current: laptopQueueChild,
            make: { [weak self] in
                let controller = QueueViewController()
                controller.listsUpNextOnly = showsPaneQueue || self?.isLaptopLayout == true
                controller.onPushRequest = { viewController in self?.dismissAndPush(viewController) }
                return controller
            },
            store: { [weak self] in self?.laptopQueueChild = $0 as? QueueViewController }
        )
    }

    func setCompanion(
        _ host: UIView, visible: Bool, current: UIViewController?,
        make: () -> UIViewController?, store: (UIViewController?) -> Void
    ) {
        host.isHidden = !visible
        if visible, current == nil, let child = make() {
            addChild(child)
            child.view.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(child.view)
            NSLayoutConstraint.activate([
                child.view.topAnchor.constraint(equalTo: host.topAnchor),
                child.view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                child.view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                child.view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            ])
            child.didMove(toParent: self)
            store(child)
        } else if !visible, let current {
            current.willMove(toParent: nil)
            current.view.removeFromSuperview()
            current.removeFromParent()
            store(nil)
        }
    }
}
