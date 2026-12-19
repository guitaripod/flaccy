import FlaccyCore
import UIKit

extension NowPlayingViewController {

    /// The line under the album names where the music is when that is somewhere else: "Playing on" the other device with its
    /// symbol, or "Moving to" it while the music travels. Otherwise it is "Playing from" the album as always. The line keeps its
    /// height either way, so the player never shifts when the music moves.
    func applyPlayingFromLine() {
        let service = PlayOnService.shared
        let album = albumLabel.text ?? ""
        if let move = service.move {
            let name = move.to == service.selfID ? PlayOnCopy.thisDevice : service.name(of: move.to)
            showPlayOnLine(PlayOnCopy.moving(to: name), symbol: PlayOnCopy.buttonSymbol)
        } else if let target = service.target {
            showPlayOnLine(PlayOnCopy.playingOn(service.name(of: target)), symbol: PlayOnCopy.symbol(for: service.kind(of: target)))
        } else {
            playingFromLabel.attributedText = nil
            playingFromLabel.textColor = .white.withAlphaComponent(0.4)
            playingFromLabel.text = album.isEmpty ? "" : String(localized: "Playing from \(album)")
            playingFromLabel.accessibilityLabel = nil
            playingFromLabel.accessibilityHint = String(localized: "Shows the album")
            playingFromLabel.isHidden = album.isEmpty
        }
    }

    private func showPlayOnLine(_ text: String, symbol: String) {
        let color = UIColor.white.withAlphaComponent(0.9)
        let line = NSMutableAttributedString()
        let configuration = UIImage.SymbolConfiguration(font: playingFromLabel.font, scale: .small)
        if let image = UIImage(systemName: symbol, withConfiguration: configuration)?.withTintColor(color, renderingMode: .alwaysOriginal) {
            line.append(NSAttributedString(attachment: NSTextAttachment(image: image)))
            line.append(NSAttributedString(string: " "))
        }
        line.append(NSAttributedString(string: text, attributes: [.font: playingFromLabel.font as Any, .foregroundColor: color]))
        playingFromLabel.attributedText = line
        playingFromLabel.accessibilityLabel = text
        playingFromLabel.accessibilityHint = PlayOnCopy.buttonHint
        playingFromLabel.isHidden = false
    }

    @objc func playingFromTapped() {
        guard PlayOnService.shared.target != nil || PlayOnService.shared.move != nil else {
            navigateToAlbum()
            return
        }
        PlayOnViewController.present(from: self, source: playingFromLabel)
    }

    /// Raises the Play On sheet from the route button, as a tap on it does.
    func presentPlayOn() {
        PlayOnViewController.present(from: self, source: airplayButton)
    }

    @objc func playOnDidChange() {
        applyPlayingFromLine()
    }
}
