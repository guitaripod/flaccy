import FlaccyCore
import UIKit

/// What stands behind the player: the artist's faint photo, or what the person put there for the album, the artist or
/// everything.
extension NowPlayingViewController {

    func followBackdropChoices() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(backdropChoiceDidChange), name: PlayerBackdropStore.didChange, object: nil)
        center.addObserver(self, selector: #selector(backdropLookDidChange(_:)), name: PlayerBackdropStore.didChangeLook, object: nil)
        center.addObserver(self, selector: #selector(backdropDidFail(_:)), name: PlayerBackdropStore.didFail, object: nil)
    }

    /// Finds what stands behind the song; the next one by the same artist on the same album costs nothing.
    func refreshBackdropPicture(artist: String, album: String) {
        let track = AudioPlayer.shared.currentTrack
        let credit = track?.albumTitle == album ? track?.credit ?? "" : ""
        let subject = BackdropSubject(artist: artist, album: album, credit: credit)
        guard subject != backdropSubject else { return }
        backdropSubject = subject
        backdropScene = nil
        readBackdropScene()
        backdropPicker?.follow(subject)
    }

    /// The sheet that changes the background, while it is open.
    private var backdropPicker: PlayerBackdropViewController? { presentedViewController as? PlayerBackdropViewController }

    /// The sheet leaves the player in reach, which can then be pulled down from under it.
    func closeBackdropPicker() {
        backdropPicker?.dismiss(animated: true)
    }

    private func readBackdropScene() {
        guard let subject = backdropSubject else { return }
        backdropTask?.cancel()
        backdropTask = Task { [weak self] in
            let worn = await PlayerBackdropStore.shared.worn(for: subject)
            guard let self, !Task.isCancelled, backdropSubject == subject else { return }
            backdropScene = worn.scene
            showBackdropScene()
        }
    }

    /// Draws what is known by now. The artist's photo often comes later than the answer that it is wanted, and what was there
    /// before stays until it does.
    func showBackdropScene() {
        if isArtistPhotoCurrent { backdropPicker?.show(artistPhoto: artistPhoto) }
        switch backdropScene {
        case .automatic where isArtistPhotoCurrent:
            backdropView.setPicture(artistPhoto, look: .automatic, animated: hasAppliedInitialState)
        case .colors:
            backdropView.setPicture(nil, look: .automatic, animated: hasAppliedInitialState)
        case .picture(let image, let look):
            backdropView.setPicture(image, look: look, animated: hasAppliedInitialState)
        case .automatic, nil:
            break
        }
    }

    @objc private func backdropChoiceDidChange() {
        readBackdropScene()
    }

    @objc private func backdropLookDidChange(_ notification: Notification) {
        guard let look = notification.object as? BackdropLook, case .picture(let image, _) = backdropScene else { return }
        backdropScene = .picture(image, look)
        backdropView.setLook(look)
    }

    @objc private func backdropDidFail(_ notification: Notification) {
        guard let message = notification.object as? String, let shown = presentedViewController?.view ?? view else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        ToastView.show(message, in: shown, style: .error)
    }

    func presentBackdropPicker() {
        guard let subject = backdropSubject else { return }
        PlayerBackdropViewController.present(for: subject, artistPhoto: isArtistPhotoCurrent ? artistPhoto : nil, from: self, source: moreButton)
    }
}
