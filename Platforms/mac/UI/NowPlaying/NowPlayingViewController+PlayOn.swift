import AppKit
import FlaccyCore

extension NowPlayingViewController {

    /// The Play On button beside the AirPlay picker, shown once a Flaccy Server is connected, as in the transport bar.
    func buildPlayOnButton() -> TransportButton {
        let button = TransportButton(
            symbolName: PlayOnCopy.buttonSymbol, pointSize: 13, accessibilityLabel: PlayOnCopy.title,
            target: self, action: #selector(showPlayOn)
        )
        button.setAccessibilityIdentifier("nowPlaying.playOn")
        button.setAccessibilityHelp(PlayOnCopy.buttonHint)
        button.widthAnchor.constraint(equalToConstant: 30).isActive = true
        button.heightAnchor.constraint(equalToConstant: 26).isActive = true
        playOnButton = button
        return button
    }

    /// Opens or closes the Play On popover under its button.
    @objc func showPlayOn() {
        if let shown = playOnPopover, shown.isShown {
            shown.performClose(nil)
            return
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = MacPlayOnViewController()
        popover.show(relativeTo: playOnButton.bounds, of: playOnButton, preferredEdge: .minY)
        playOnPopover = popover
    }

    /// The window of the Play On popover while it shows.
    var playOnPopoverWindow: NSWindow? {
        playOnPopover?.isShown == true ? playOnPopover?.contentViewController?.view.window : nil
    }

    /// The button lights with the other device's symbol while the music plays there, and the line under the artist says so.
    @objc func playOnChanged() {
        let service = PlayOnService.shared
        let target = service.target
        playOnButton.isHidden = service.serverName == nil
        playOnButton.isActiveToggle = target != nil
        playOnButton.setSymbol(target.map { PlayOnCopy.symbol(for: service.kind(of: $0)) } ?? PlayOnCopy.buttonSymbol, pointSize: 13)
        playOnButton.toolTip = target.map { PlayOnCopy.playingOn(service.name(of: $0)) } ?? PlayOnCopy.title
        applyAlbumLine()
    }

    /// The line under the artist: the device the music plays on, or is moving to, when that is somewhere else, as the
    /// iPhone's player says it; otherwise the album.
    func applyAlbumLine() {
        let service = PlayOnService.shared
        let away: String? = if let move = service.move {
            PlayOnCopy.moving(to: move.to == service.selfID ? PlayOnCopy.thisDevice : service.name(of: move.to))
        } else {
            service.target.map { PlayOnCopy.playingOn(service.name(of: $0)) }
        }
        albumLabel.stringValue = away ?? albumTitle
        albumLabel.textColor = away == nil ? MacColors.secondaryLabel : .controlAccentColor
        albumLabel.isHidden = albumLabel.stringValue.isEmpty
    }
}
