import FlaccyEngine
import MidgarCore
import UIKit

/// Ties the floating lyrics to the iPhone and iPad app: where they come from, where they lead back to and when they may open by
/// themselves.
@MainActor
final class FloatingLyricsDoor: FloatingLyricsHost {

    private weak var window: UIWindow?
    private weak var player: PlayerContainerViewController?

    init(window: UIWindow, player: PlayerContainerViewController) {
        self.window = window
        self.player = player
        FloatingLyrics.shared.host = self
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(settingChanged), name: FloatingLyricsSetting.didChange, object: nil)
        center.addObserver(self, selector: #selector(songChanged), name: AudioPlayer.trackDidChange, object: nil)
        settingChanged()
    }

    var floatingWindow: UIWindow? { window }

    func openLyricsPage() {
        player?.showLyrics()
    }

    func pressPlayPause() {
        AudioPlayer.shared.togglePlayPause()
    }

    func sayFloatingFailed(_ message: String) {
        guard let window else { return }
        ToastView.show(message, in: window, style: .error)
    }

    @objc private func settingChanged() {
        FloatingLyrics.shared.setOpensWhenLeaving(FloatingLyricsSetting.opensWhenLeaving)
    }

    @objc private func songChanged() {
        FloatingLyrics.shared.waitForLeaving()
    }
}
