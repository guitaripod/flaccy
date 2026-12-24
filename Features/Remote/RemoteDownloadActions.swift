import FlaccyCore
import UIKit

/// The download entries of the song, album and playlist menus on iPhone and iPad, and the question before a big one.
@MainActor
enum RemoteDownloadActions {

    /// The menu entry for these tracks: nil when none is from a server, Remove Download when every remote one is
    /// downloaded already, Stop Downloading while the rest are on their way, Download otherwise.
    static func action(for tracks: [Track], in host: UIViewController) -> UIAction? {
        action(forPaths: tracks.compactMap { $0.remoteSong?.path }, in: host)
    }

    static func action(forPaths paths: [String], in host: UIViewController) -> UIAction? {
        guard let state = RemoteDownloads.menuState(for: paths) else { return nil }
        let remote = paths.filter(RemoteTrackPath.isRemote)
        switch state {
        case .download:
            return UIAction(title: RemoteCopy.downloadAction, image: UIImage(systemName: "arrow.down.circle")) { [weak host] _ in
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                guard let host else { return }
                download(paths: remote, from: host)
            }
        case .stopDownloading:
            return stopAction(paths: remote)
        case .removeDownload:
            return removeAction(paths: remote, in: host)
        }
    }

    /// The entry for a menu that stays on a bar button, worked out each time the menu opens because the songs may have
    /// arrived since it was built. Nil when none of them is from a server.
    static func standingEntry(for tracks: [Track], in host: UIViewController) -> UIMenuElement? {
        guard tracks.contains(where: { $0.remoteSong != nil }) else { return nil }
        return UIDeferredMenuElement.uncached { [weak host] finish in
            finish([host.flatMap { action(for: tracks, in: $0) }].compactMap { $0 })
        }
    }

    /// The menu of a Download button whose songs are here or on their way.
    static func menu(for offer: RemoteDownloadOffer, paths: [String], in host: UIViewController) -> UIMenu {
        switch offer {
        case .nothing, .download:
            return UIMenu()
        case .downloaded:
            return UIMenu(children: [removeAction(paths: paths, in: host)])
        case .downloading, .waitingForConnection:
            return UIMenu(children: [pauseAction(), stopAction(paths: paths)])
        case .paused:
            return UIMenu(children: [resumeAction(title: RemoteCopy.resumeDownloads), stopAction(paths: paths)])
        case .stuck(let reason, _, _):
            return UIMenu(title: reason, children: [
                resumeAction(title: String(localized: "Try Again")), stopAction(paths: paths),
            ])
        }
    }

    /// Downloads what is missing of these songs, after a yes when that is a lot.
    static func download(paths: [String], from host: UIViewController) {
        Task { @MainActor [weak host] in
            let (wanted, question) = await RemoteDownloadQuestion.about(paths)
            guard let host, !wanted.isEmpty else { return }
            guard question.needsAnswer else { return start(wanted, in: host.view) }
            let alert = UIAlertController(title: question.title, message: question.message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
            let yes = UIAlertAction(title: RemoteCopy.downloadAction, style: .default) { [weak host] _ in
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                if let host { start(wanted, in: host.view) }
            }
            alert.addAction(yes)
            alert.preferredAction = yes
            host.present(alert, animated: true)
        }
    }

    private static func start(_ paths: [String], in view: UIView) {
        Task { @MainActor in
            if let refusal = await RemoteDownloads.request(paths: paths) {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                ToastView.show(refusal, in: view, style: .error)
            } else {
                ToastView.show(RemoteCopy.downloading(paths.count), in: view, style: .info)
            }
        }
    }

    private static func pauseAction() -> UIAction {
        UIAction(title: RemoteCopy.pauseDownloads, image: UIImage(systemName: "pause")) { _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            RemoteDownloadQueue.shared.pause()
        }
    }

    private static func resumeAction(title: String) -> UIAction {
        UIAction(title: title, image: UIImage(systemName: "arrow.clockwise")) { _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            RemoteDownloadQueue.shared.resume()
        }
    }

    private static func stopAction(paths: [String]) -> UIAction {
        UIAction(title: RemoteCopy.stopDownloading, image: UIImage(systemName: "stop.circle")) { _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            RemoteDownloadQueue.shared.stop(paths)
        }
    }

    private static func removeAction(paths: [String], in host: UIViewController) -> UIAction {
        UIAction(title: RemoteCopy.removeDownloadAction, image: UIImage(systemName: "xmark.circle")) { [weak host] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            Task { @MainActor in
                let removed = await RemoteDownloads.remove(paths: paths)
                guard let host else { return }
                ToastView.show(RemoteCopy.downloadsRemoved(removed), in: host.view, style: .info)
            }
        }
    }
}
