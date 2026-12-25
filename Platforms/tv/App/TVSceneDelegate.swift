import MidgarCore
import MidgarUI
import UIKit

final class TVSceneDelegate: UIResponder, UIWindowSceneDelegate {

    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = TVWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .dark
        window.tintColor = TVColor.accent
        window.backgroundColor = TVColor.ground
        MidgarTheme.install(MidgarTheme(accent: MidgarColor(TVColor.accent)))
        let root = TVRootViewController()
        window.rootViewController = root
        window.onActivity = { [weak root] in root?.noteActivity() ?? false }
        window.onPlayPause = { TVPlayPause.press() }
        TVRouter.shared.root = root
        TVRouter.shared.window = window
        window.makeKeyAndVisible()
        self.window = window
        LibraryGate.shared.whenOpen { [weak self] in self?.startWithLibrary() }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        LibraryGate.shared.open()
        guard LibraryGate.shared.isOpen else { return }
        ServerSyncLifecycle.shared.becameActive()
        TVServerKeeper.shared.becameActive()
        RemoteLaunch.becameActive()
        Task { await FlaccyModelRegion.refresh() }
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        guard LibraryGate.shared.isOpen else { return }
        ServerSyncLifecycle.shared.enteredBackground()
        AudioPlayer.shared.saveQueueState()
    }

    private func startWithLibrary() {
        RemoteLaunch.start()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(paywallRequired), name: PurchaseManager.paywallRequired, object: nil)
        center.addObserver(self, selector: #selector(playbackFailed(_:)), name: RemoteAvailability.playbackUnavailable, object: nil)
        PlayOnService.shared.present = { message, style in TVRouter.shared.toast(message, style: Self.toast(style)) }
    }

    private static func toast(_ style: PlayOnService.NoticeStyle) -> TVToast.Style {
        switch style {
        case .info: .info
        case .success: .success
        case .error: .error
        }
    }

    @objc private func paywallRequired() {
        TVRouter.shared.openPaywall()
    }

    @objc private func playbackFailed(_ notification: Notification) {
        guard let message = notification.userInfo?[RemoteAvailability.messageKey] as? String else { return }
        TVRouter.shared.toast(message, style: .error)
        TVServerKeeper.shared.check()
    }
}
