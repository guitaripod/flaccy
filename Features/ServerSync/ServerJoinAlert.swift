import FlaccyCore
import UIKit

/// Asks, over whatever is on the iPhone's or iPad's screen, whether a device that wants to join this person's Flaccy Server may.
@MainActor
final class ServerJoinAlert {

    private weak var window: UIWindow?
    private weak var alert: UIAlertController?
    private var opening: Task<Void, Never>?

    init(window: UIWindow) {
        self.window = window
    }

    func start() {
        ServerJoinRequests.shared.onQuestion = { [weak self] device in self?.show(device) }
    }

    private func show(_ device: ServerWaitingDevice?) {
        opening?.cancel()
        alert?.dismiss(animated: true)
        guard let device else { return }
        opening = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if let page = self.freePage { return self.ask(device, over: page) }
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
    }

    /// The page on top, once the app is in front and no other alert or a page on its way is there.
    private var freePage: UIViewController? {
        guard window?.windowScene?.activationState == .foregroundActive,
              let top = TrialRunwayPresenter.topmostViewController(in: window),
              !(top is UIAlertController), !top.isBeingPresented, !top.isBeingDismissed
        else { return nil }
        return top
    }

    private func ask(_ device: ServerWaitingDevice, over page: UIViewController) {
        let server = ServerSyncService.engine.connectedServer?.name ?? String(localized: "Flaccy Server")
        let alert = UIAlertController(
            title: ServerJoinCopy.title(device), message: ServerJoinCopy.body(device, server: server), preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: ServerJoinCopy.deny, style: .cancel) { [weak self] _ in self?.answer(device, allow: false) })
        let allow = UIAlertAction(title: ServerJoinCopy.allow, style: .default) { [weak self] _ in self?.answer(device, allow: true) }
        alert.addAction(allow)
        alert.preferredAction = allow
        alert.view.accessibilityIdentifier = "server.join"
        self.alert = alert
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        page.present(alert, animated: true)
    }

    private func answer(_ device: ServerWaitingDevice, allow: Bool) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task { [weak self] in
            do {
                try await ServerJoinRequests.shared.answer(device, allow: allow)
                if allow { self?.say(ServerJoinCopy.allowed(device), style: .success) }
            } catch {
                ServerJoinRequests.shared.dismiss(device)
                self?.say(ServerJoinCopy.failed, style: .error)
            }
        }
    }

    private func say(_ message: String, style: ToastView.Style) {
        guard let window else { return }
        UINotificationFeedbackGenerator().notificationOccurred(style == .error ? .error : .success)
        ToastView.show(message, in: window, style: style)
    }
}
