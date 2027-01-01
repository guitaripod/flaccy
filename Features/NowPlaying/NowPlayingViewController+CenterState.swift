import AVFoundation
import MidgarCore
import AVKit
import Combine
import UIKit

extension NowPlayingViewController {

    /// Switches the center region between the artwork column and in-place
    /// lyrics/queue content. States are exclusive; the lyrics and queue
    /// controllers are embedded as children and kept.
    func setCenterState(_ target: CenterState) {
        settleNotesMoveAtOnce()
        guard target != headedState else { return }
        if target == .lyrics, AudioPlayer.shared.currentTrack == nil { return }
        if target == .notes, !behindTheSong.hasSong { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let pageMove, target == pageMoveEnds?.start || target == pageMoveEnds?.goal {
            pageMove.glide(finishes: target == pageMoveEnds?.goal)
            updateStateCapsules()
            return
        }
        settleMovesAtOnce()
        guard target != centerState else { return }
        guard pagesFollowFinger, hasAppliedInitialState, pagesAreAwake else {
            swapCenter(to: target)
            return
        }
        switch (centerState, target) {
        case (.artwork, .notes), (.notes, .artwork): glideNotes(onNotes: target == .notes)
        case (.artwork, _), (_, .artwork): glidePage(to: target)
        case (.lyrics, .queue), (.queue, .lyrics): turnPage(to: target)
        default: swapCenter(to: target)
        }
    }

    /// Changes the centre with a crossfade, where nothing is there for a finger to carry.
    private func swapCenter(to target: CenterState) {
        let previous = centerState
        centerState = target
        cancelControlsRest()
        controlsLevel = pageHasColumn ? .slim : .full
        if target == .notes { behindTheSong.prepareToShow() }
        let child = page(for: target)
        if let child { embedPage(child) }
        if child != nil || previous == .notes { showOnly([child].compactMap { $0 }) }
        animateCenterTransition(from: previous, to: target)
        centerStateDidChange(to: target)
        restControlsSoon()
    }

    /// Everything a new centre state settles besides the move itself: the capsules, the pose's arrangement, the
    /// laptop companions, the pane's spread and what VoiceOver reads.
    func centerStateDidChange(to target: CenterState) {
        updateStateCapsules()
        settleWaterOnPage()
        if layoutMode == .landscape { followCentreInLandscape() }
        syncLaptopCompanions()
        if isPaneMode, AdaptiveLayout.centerStateSpreadsPane(style: paneStyle) {
            onFocusRequest?(target != .artwork)
        }
        if isFocused { view.setNeedsLayout() }
        setupAccessibilityOrder()
        UIAccessibility.post(notification: .layoutChanged, argument: target == .artwork ? artworkContainer : pagesNameTheSong ? compactHeader : stateContentContainer)
        if target == .artwork { prewarmPagesSoon() }
        MidgarLog.info("Now Playing center state -> \(target)", category: .ui)
    }

    func updateStateCapsules() {
        let shown = headedState
        for (state, button, capsule) in [
            (CenterState.lyrics, lyricsButton, lyricsCapsule), (.queue, queueButton, queueCapsule),
            (.lyrics, lyricsToggle, lyricsToggleCapsule), (.queue, queueToggle, queueToggleCapsule),
        ] {
            capsule?.setActive(shown == state, animated: hasAppliedInitialState)
            button.tintColor = shown == state ? .white : .white.withAlphaComponent(0.7)
            button.accessibilityValue = shown == state ? String(localized: "Shown") : nil
        }
        updateQueueBadge()
    }

    static let crossfade: TimeInterval = 0.32

    /// Crossfade-and-scale morph between the artwork column and the compact
    /// header + child content; alpha-only under Reduce Motion.
    func animateCenterTransition(from previous: CenterState, to target: CenterState) {
        let showsArtwork = target == .artwork
        let keepsArtwork = showsArtwork || isFocusLayout
        clearWater()
        coverPart.stir(for: Self.crossfade)
        artworkGroup.isUserInteractionEnabled = keepsArtwork
        compactHeader.isUserInteractionEnabled = !keepsArtwork && pagesNameTheSong
        stateContentContainer.isUserInteractionEnabled = !showsArtwork
        stateContentContainer.accessibilityElementsHidden = showsArtwork

        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let apply = { [self] in
            artworkGroup.alpha = keepsArtwork ? 1 : 0
            compactHeader.alpha = keepsArtwork || !pagesNameTheSong ? 0 : 1
            stateContentContainer.alpha = showsArtwork ? 0 : 1
            backdropView.setPage(keepsArtwork ? 0 : 1)
            if !reduceMotion {
                artworkGroup.transform = keepsArtwork ? .identity : CGAffineTransform(scaleX: 0.94, y: 0.94)
                stateContentContainer.transform = showsArtwork
                    ? CGAffineTransform(translationX: 0, y: 12)
                    : .identity
                applyControlsPose()
            }
        }
        guard hasAppliedInitialState, pagesAreAwake else {
            artworkGroup.transform = .identity
            stateContentContainer.transform = .identity
            applyControlsPose()
            apply()
            return
        }
        guard !reduceMotion else {
            artworkGroup.transform = .identity
            stateContentContainer.transform = .identity
            applyControlsPose()
            if !showsArtwork { stateContentContainer.alpha = 0 }
            UIView.animate(withDuration: 0.2, delay: 0, options: [.allowUserInteraction], animations: apply)
            return
        }
        if !showsArtwork {
            stateContentContainer.alpha = 0
            stateContentContainer.transform = CGAffineTransform(translationX: 0, y: 12)
        }
        let animator = UIViewPropertyAnimator(duration: Self.crossfade, dampingRatio: 0.84, animations: apply)
        animator.startAnimation(afterDelay: waterClears)
    }

    func navigateToArtist() {
        guard let track = AudioPlayer.shared.currentTrack else { return }
        TrackContextMenu.openArtist(of: track, push: dismissAndPush)
    }

    func navigateToAlbum() {
        guard let track = AudioPlayer.shared.currentTrack else { return }
        TrackContextMenu.openAlbum(of: track, in: self, push: dismissAndPush)
    }

    func dismissAndPush(_ viewController: UIViewController) {
        if isPaneMode, paneStyle == .column, isFocused { requestColumnSpread(false) }
        if let morphContainer {
            morphContainer.collapseAndPush(viewController)
            return
        }
        dismiss(animated: true) {
            guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
                  let rootVC = scene.windows.first?.rootViewController,
                  let tabs = rootVC.children.compactMap({ $0 as? AppTabBarController }).first else { return }
            tabs.pushOnSelected(viewController)
        }
    }
}
