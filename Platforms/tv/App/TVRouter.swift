import FlaccyCore
import FlaccyEngine
import MidgarBoardUI
import MidgarCore
import UIKit

/// Opens the screens of the TV app from anywhere in it.
@MainActor
final class TVRouter {

    static let shared = TVRouter()

    weak var root: TVRootViewController?
    /// Where a message goes: a full-screen page takes the root's own view out of its window while it is up.
    weak var window: UIWindow?

    func toast(_ message: String, style: TVToast.Style = .info) {
        TVToast.show(message, style: style, at: root?.placeForMessages ?? .init(), in: window)
    }

    func showVolume(_ level: Double) {
        TVVolumeView.show(level, atFoot: root?.placeForMessages.isAtFoot ?? false, in: window)
    }

    /// Lets the light behind the library take a cover's colours.
    func light(_ cover: TVCover.Key?) {
        guard let cover else { return }
        root?.light(cover)
    }

    func open(_ album: Album) {
        push(TVTrackListViewController(source: .album(album)))
    }

    func open(_ source: TVTrackListSource) {
        push(TVTrackListViewController(source: source))
    }

    func openArtist(_ name: String) {
        push(TVArtistViewController(artist: name))
    }

    /// Puts a page over the library, out of the way of the player or a sheet that asked for it.
    func push(_ page: UIViewController) {
        guard let root else { return }
        if root.presentedViewController != nil {
            root.dismiss(animated: true) { root.push(page) }
        } else {
            root.push(page)
        }
    }

    func openPlayer() {
        guard let root, !(root.topPresented is TVPlayerViewController) else { return }
        guard root.presentedViewController == nil else { return }
        root.present(TVPlayerViewController(), animated: true)
    }

    /// The player with its lyrics open, in the place of whatever was over the library.
    func openLyrics() {
        guard let root else { return }
        if let player = root.topPresented as? TVPlayerViewController { return player.showLyrics() }
        root.dismiss(animated: false)
        let player = TVPlayerViewController()
        player.showLyrics()
        root.present(player, animated: false)
    }

    func openPaywall() {
        guard let top = root?.topPresented, !(top is TVPaywallViewController), !(top is UIAlertController) else { return }
        top.present(TVPaywallViewController(), animated: true)
    }

    /// Connecting to a server, over the library; from the welcome it is the welcome's own next page.
    func openConnect() {
        guard let top = root?.topPresented else { return }
        let stack = TVConnectNavigationController(rootViewController: TVConnectViewController())
        top.present(stack, animated: true)
    }

    /// Leaves the welcome, or a connection made over the library, for the library itself.
    func enterLibrary(then finish: @escaping () -> Void = {}) {
        guard let root else { return }
        root.dismissAll {
            root.show(.library)
            finish()
        }
    }

    /// Back to the beginning, once this TV has no server and no music.
    func leaveLibrary() {
        guard let root else { return }
        root.dismissAll { root.show(.welcome) }
    }

    /// The server that holds what was asked for does not answer: says so, looks for it again, and offers another try.
    func sayServerIsAway() {
        let name = TVServerKeeper.shared.serverName ?? String(localized: "Flaccy Server")
        TVServerKeeper.shared.check()
        let copy = FailureCopy(.unreachable(server: name))
        toast("\(copy.title). \(copy.body)", style: .error)
    }

    func alert(_ title: String, _ message: String?, actions: [UIAlertAction] = []) {
        guard let top = root?.topPresented else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        actions.forEach(alert.addAction)
        if actions.isEmpty { alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default)) }
        top.present(alert, animated: true)
    }
}
