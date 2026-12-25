import FlaccyCore
import FlaccyEngine
import MidgarCore
import UIKit

/// The bottom of the TV app: the light behind everything, and on it the one thing the person is at. That is the welcome until a
/// server or the sample album is there, the library from then on, or a page that says why the library cannot be opened.
final class TVRootViewController: UIViewController {

    enum Face: Equatable {
        case closed
        case welcome
        case library
    }

    private static let enteredKey = "flaccy.tv.entered"

    private let backdrop = TVBackdropView()
    private var stack: UINavigationController?
    private(set) var face: Face?
    private var settling: NSObjectProtocol?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(backdrop)
        backdrop.pin(to: view)
        LibraryGate.shared.open()
        show(opening)
        LibraryGate.shared.whenOpen { [weak self] in
            guard let self, self.face == .closed else { return }
            self.show(self.opening)
        }
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        stack.map { [$0] } ?? []
    }

    private var opening: Face {
        guard LibraryGate.shared.isOpen else { return .closed }
        if TVServerKeeper.shared.hasServer || ServerSyncService.engine.connectedServer != nil { return .library }
        return UserDefaults.standard.bool(forKey: Self.enteredKey) ? .library : .welcome
    }

    func show(_ next: Face) {
        guard next != face else { return }
        face = next
        if next != .closed { UserDefaults.standard.set(next == .library, forKey: Self.enteredKey) }
        let made: UINavigationController = switch next {
        case .closed: UINavigationController(rootViewController: TVClosedLibraryViewController())
        case .welcome: TVConnectNavigationController(rootViewController: TVWelcomeViewController())
        case .library: UINavigationController(rootViewController: TVTabController())
        }
        made.setNavigationBarHidden(true, animated: false)
        swap(to: made)
        if next == .library { returnToWelcomeIfEmpty() }
    }

    private func swap(to next: UINavigationController) {
        let previous = stack
        stack = next
        addChild(next)
        next.view.backgroundColor = .clear
        next.view.alpha = previous == nil ? 1 : 0
        view.addSubview(next.view)
        next.view.pin(to: view)
        next.didMove(toParent: self)
        guard let previous else { return }
        previous.willMove(toParent: nil)
        UIView.animate(withDuration: TVMetrics.Duration.scene, delay: 0, options: .curveEaseInOut) {
            next.view.alpha = 1
            previous.view.alpha = 0
        } completion: { _ in
            previous.view.removeFromSuperview()
            previous.removeFromParent()
        }
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
    }

    /// A TV without a server whose sample album the system has cleared away starts over.
    private func returnToWelcomeIfEmpty() {
        if let settling { NotificationCenter.default.removeObserver(settling) }
        settling = NotificationCenter.default.addObserver(
            forName: Library.loadingStateChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.face == .library, Library.shared.hasSettledFirstLoad, Library.shared.albums.isEmpty,
                      !Library.shared.isLoading, !TVServerKeeper.shared.hasServer, !SampleMusicService.shared.isDownloading
                else { return }
                TVRouter.shared.leaveLibrary()
            }
        }
    }

    func push(_ page: UIViewController) {
        stack?.pushViewController(page, animated: true)
    }

    func light(_ cover: TVCover.Key) {
        backdrop.show(albumTitle: cover.title, artist: cover.artist)
    }

    /// The library's tabs, while they are what the person looks at or stand right under it.
    var tabs: TVTabController? { stack?.topViewController as? TVTabController }

    /// At the foot where the tabs stand at the top, and over the song where the player shows something beside it.
    var placeForMessages: TVToast.Place {
        if let player = topPresented as? TVPlayerViewController { return player.placeForMessages }
        return .init(isAtFoot: topPresented === self && tabs != nil)
    }

    var topPresented: UIViewController {
        var top: UIViewController = self
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    func dismissAll(then finish: @escaping () -> Void) {
        guard presentedViewController != nil else { return finish() }
        dismiss(animated: true, completion: finish)
    }

    /// Every press and touch of the remote comes by here first; true when it only woke the resting player.
    func noteActivity() -> Bool {
        if let player = topPresented as? TVPlayerViewController { return player.noteActivity() }
        return tabs?.noteActivity() ?? false
    }
}
