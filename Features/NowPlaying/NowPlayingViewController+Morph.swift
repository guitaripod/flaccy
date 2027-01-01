import AVFoundation
import MidgarCore
import AVKit
import Combine
import UIKit

extension NowPlayingViewController {

    /// The frame the morph proxy should land on, in this controller's own
    /// coordinate space (identical to the morph container's, since this view is
    /// pinned full-screen and never transformed — a transform would corrupt the
    /// safe-area-derived layout): the big artwork card normally, or the compact
    /// header's artwork when lyrics/queue are shown.
    func artworkMorphFrame() -> CGRect {
        view.layoutIfNeeded()
        if centerState != .artwork {
            return compactArtworkView.convert(compactArtworkView.bounds, to: view)
        }
        guard let parent = artworkContainer.superview else { return artworkContainer.frame }
        return parent.convert(artworkContainer.frame, to: view)
    }

    var artworkMorphCornerRadius: CGFloat {
        centerState == .artwork ? 20 : 10
    }

    /// Hides the player's own artwork views so the morph proxy owns the
    /// artwork while the surrounding chrome cross-fades independently.
    func setArtworkHiddenForMorph(_ hidden: Bool) {
        let alpha: CGFloat = hidden ? 0 : 1
        if artworkContainer.alpha != alpha { coverPart.stir() }
        backdropView.setCoverLanded(!hidden)
        artworkContainer.alpha = alpha
        compactArtworkView.alpha = alpha
    }

    /// Drives the ambient backdrop from the morph container: it runs only while
    /// the player is expanded, and stays paused behind the docked mini player.
    func setBackdropActive(_ active: Bool) {
        morphBackdropActive = active
        if active {
            catchUpWithPlayback()
            behindTheSong.playerOpened()
            behindTheSong.nudgeOnce()
            wakePagesInSight()
            prewarmPagesSoon()
            restControlsSoon()
            guard !scrubber.isScrubbing else { return }
            backdropView.setPaused(false)
        } else {
            settleMovesAtOnce()
            wakePagesInSight()
            cancelControlsRest()
            behindTheSong.playerClosed()
            backdropView.setPaused(true)
            closeBackdropPicker()
        }
    }

    func setPaneMode(_ enabled: Bool, style: AdaptiveLayout.SplitStyle = .halves) {
        isPaneMode = enabled
        paneStyle = style
        grabberControl.isHidden = enabled
        updateColumnControls()
        fitColumnPane()
        view.setNeedsLayout()
        if enabled {
            if AdaptiveLayout.centerStateSpreadsPane(style: style) { onFocusRequest?(centerState != .artwork) }
        } else {
            setFocused(false)
        }
    }

    /// Asked for by the container once the window gives the player the whole
    /// width, or taken back when the library returns beside it.
    func setFocused(_ focused: Bool) {
        guard focused != isFocused else { return }
        isFocused = focused
        updateColumnControls()
        fitColumnPane()
        view.setNeedsLayout()
    }

    /// The column's own controls: put the column away and spread it over the
    /// window while it stands beside the library, and only the way back while
    /// it is spread.
    func updateColumnControls() {
        let column = isPaneMode && paneStyle == .column
        columnToggle.isHidden = !column || isFocused
        columnSpreadToggle.isHidden = !column || isFocused
        columnReturnToggle.isHidden = !column || !isFocused
        for control in columnToggles {
            control.liesOnWater = backdropView.water != nil
            if !control.isHidden { view.bringSubviewToFront(control) }
        }
    }

    /// The column's buttons in the player's top corner.
    var columnToggles: [GlassCapsule] { [columnToggle, columnSpreadToggle, columnReturnToggle] }

    /// Spreads the column over the whole window, or brings it back beside the
    /// library: the person's choice, from the column's buttons, ⇧⌘F or Escape
    /// (a menu command, so it never takes the keyboard from a text field).
    func requestColumnSpread(_ spread: Bool) {
        guard isPaneMode, paneStyle == .column, spread != isFocused else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onFocusRequest?(spread)
    }

    func showQueueCenterState() {
        setCenterState(.queue)
    }

    func showLyricsCenterState() {
        setCenterState(.lyrics)
    }

    /// Whether a downward drag at the given point should collapse the player
    /// rather than be consumed by an interactive control or a mid-scroll list.
    /// Always refused mid-scrub so a drifting scrub finger can never hand the
    /// touch to the collapse gesture, and over lyrics, the queue or Behind the
    /// Song, where a pull from the top brings the cover back instead.
    func morphCollapseAllowed(at point: CGPoint) -> Bool {
        guard !scrubber.isScrubbing, notesMove == nil, pageMove == nil, controlsMove == nil,
              !pagesTakePull(at: point), !controlsTakePull(at: point) else { return false }
        guard let hit = view.hitTest(point, with: nil) else { return true }
        var node: UIView? = hit
        while let current = node, current !== view {
            if current === scrubber || current === volume {
                return false
            }
            if let scroll = current as? UIScrollView,
               scroll.contentOffset.y > -scroll.adjustedContentInset.top + 0.5 {
                return false
            }
            node = current.superview
        }
        return true
    }
}
