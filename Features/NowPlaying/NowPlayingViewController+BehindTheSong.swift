import MidgarCore
import UIKit

extension NowPlayingViewController {

    /// Lays Behind the Song over the player and decides, for every vertical drag, whether it scrolls the cards or moves the player.
    func setupBehindTheSong() {
        behindTheSong.install(in: self)
        behindTheSong.notesView.allowsScroll = { [weak self] point, _ in
            self?.behindTheSongMayScroll(at: point) ?? false
        }
        behindTheSong.onCoverChange = { [weak self] covers in
            guard let self else { return }
            setupAccessibilityOrder()
            UIAccessibility.post(notification: .layoutChanged, argument: covers ? behindTheSong.bar : playPauseButton)
        }
    }

    /// A drag scrolls the notes once they are up wherever it starts; at rest it leaves alone what has its own drag:
    /// the scrubber, the volume, the lyrics and queue lists, and the action row while it is being rearranged.
    func behindTheSongMayScroll(at point: CGPoint) -> Bool {
        guard !behindTheSong.notesView.isHidden, !scrubber.isScrubbing, actionRowEditor?.isEditing != true else { return false }
        guard behindTheSong.isResting else { return true }
        let blockers: [UIView] = [scrubber, volumeSlider, stateContentContainer, laptopLyricsHost, laptopQueueHost]
        for blocker in blockers where !blocker.isHidden && blocker.alpha > 0.01 && blocker.window != nil {
            let local = blocker.convert(point, from: view)
            if blocker.bounds.insetBy(dx: 0, dy: -10).contains(local) { return false }
        }
        return true
    }

    /// Fades what sits at the top of the player (the grabber, the column's buttons) while the notes' bar takes their
    /// place, and keeps them from taking a tap they cannot be seen to offer.
    func fadeTopChrome(_ alpha: CGFloat) {
        let controls: [UIView] = [grabberControl, columnToggle, columnSpreadToggle, columnReturnToggle]
        for control in controls {
            control.alpha = alpha
            control.isUserInteractionEnabled = alpha > 0.5
        }
    }

    /// The round ••• beside the heart: everything the long press on the cover offers, a tap away and in sight, with
    /// Behind the Song first.
    func makeMoreButton() -> UIButton {
        moreButton.setImage(UIImage(systemName: "ellipsis.circle", withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)), for: .normal)
        moreButton.tintColor = UIColor.white.withAlphaComponent(0.82)
        moreButton.accessibilityLabel = String(localized: "More")
        moreButton.accessibilityIdentifier = "nowplaying.more"
        moreButton.showsMenuAsPrimaryAction = true
        moreButton.setContentHuggingPriority(.required, for: .horizontal)
        moreButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        moreButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            moreButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            moreButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        moreButton.menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self, let track = AudioPlayer.shared.currentTrack else {
                    completion([])
                    return
                }
                completion(playerMenu(for: track).children)
            },
        ])
        moreButton.addAction(UIAction { _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }, for: .menuActionTriggered)
        return moreButton
    }

    /// The song's whole menu as the player offers it: Behind the Song, then what every song's menu holds, with the
    /// cover to share when there is one.
    func playerMenu(for track: Track) -> UIMenu {
        var extras: [UIMenuElement] = []
        if let artwork = artworkView.image, artworkView.contentMode == .scaleAspectFill {
            extras.append(UIMenu(options: .displayInline, children: [
                UIAction(title: String(localized: "Share Artwork"), image: UIImage(systemName: "photo")) { [weak self] _ in
                    self?.shareArtworkImage(artwork)
                },
            ]))
        }
        let menu = TrackContextMenu.build(
            for: track,
            in: self,
            push: { [weak self] viewController in self?.dismissAndPush(viewController) },
            context: TrackContextMenu.Context(includeQueueActions: false, hideLyrics: true, extraSections: extras)
        )
        let notes = UIAction(title: BehindTheSongCopy.sectionTitle, image: UIImage(systemName: "text.below.photo")) { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.showBehindTheSong()
        }
        notes.accessibilityIdentifier = "nowplaying.menu.behindTheSong"
        return menu.replacingChildren([UIMenu(options: .displayInline, children: [notes])] + menu.children)
    }

    /// Brings the notes up over the player, from the menu or a debug route.
    func showBehindTheSong() {
        if centerState != .artwork { setCenterState(.artwork) }
        behindTheSong.showNotes()
    }
}
