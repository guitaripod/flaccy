import UIKit

extension TVRouter: FloatingLyricsHost {

    var floatingWindow: UIWindow? { window }

    func openLyricsPage() { openLyrics() }

    func pressPlayPause() { TVPlayPause.press() }

    func sayFloatingFailed(_ message: String) { toast(message, style: .error) }
}
