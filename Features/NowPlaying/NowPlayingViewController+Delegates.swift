import AVFoundation
import MidgarCore
import AVKit
import Combine
import UIKit

extension NowPlayingViewController: UIGestureRecognizerDelegate {

    /// Restricts the track pan to strictly horizontally dominant drags,
    /// judged by accumulated translation (velocity is unreliable at
    /// recognition time), so vertical drags over the artwork always fall
    /// through to the container's collapse pan.
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        if pan === notesPan { return notesPanShouldBegin(pan) }
        if pan === pagePan { return pagePanShouldBegin(pan) }
        if pan === controlsPan { return controlsPanShouldBegin(pan) }
        let translation = pan.translation(in: view)
        let drag = hypot(translation.x, translation.y) > 2 ? translation : pan.velocity(in: view)
        return abs(drag.x) > abs(drag.y)
    }

    /// A swipe up that starts after the finger rested long enough to tilt the cover still lifts it: the tilt lets the
    /// swipe take over and springs flat.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer === notesPan && other.name == Self.coverTiltName
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        gestureRecognizer !== controlsPan || controlsPanMayReceive(touch)
    }

    /// The queue's rows open their own swipes only once the drag turned out not to turn the page. Its scrolling never
    /// waits.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        guard gestureRecognizer === pagePan, other is UIPanGestureRecognizer, let list = other.view as? UIScrollView else {
            return false
        }
        return other !== list.panGestureRecognizer
    }
}

extension NowPlayingViewController: UIContextMenuInteractionDelegate {

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let track = AudioPlayer.shared.currentTrack else { return nil }
        if interaction.view === artworkContainer {
            return artworkContextMenuConfiguration(track: track)
        }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            let copyTitle = UIAction(title: String(localized: "Copy Title"), image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.string = track.title
            }
            let copyArtist = UIAction(title: String(localized: "Copy Artist"), image: UIImage(systemName: "person")) { _ in
                UIPasteboard.general.string = track.artist
            }
            let copyBoth = UIAction(title: String(localized: "Copy Track Info"), image: UIImage(systemName: "music.note")) { _ in
                UIPasteboard.general.string = "\(track.artist) — \(track.title)"
            }
            return UIMenu(children: [copyTitle, copyArtist, copyBoth])
        }
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willDisplayMenuFor configuration: UIContextMenuConfiguration,
        animator: UIContextMenuInteractionAnimating?
    ) {
        guard interaction.view === artworkContainer else { return }
        artworkView.layer.removeAnimation(forKey: "tiltRelease")
        artworkView.layer.transform = CATransform3DIdentity
        coverPart.hold(.menu)
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willEndFor configuration: UIContextMenuConfiguration,
        animator: UIContextMenuInteractionAnimating?
    ) {
        guard interaction.view === artworkContainer else { return }
        guard let animator else { return coverPart.release(.menu) }
        animator.addCompletion { [weak self] in self?.coverPart.release(.menu) }
    }

    func artworkContextMenuConfiguration(track: Track) -> UIContextMenuConfiguration {
        UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            self?.playerMenu(for: track)
        }
    }
}
