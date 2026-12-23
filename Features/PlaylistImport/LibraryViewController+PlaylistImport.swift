import FlaccyCore
import FlaccyEngine
import MidgarCore
import UIKit

/// Playlists other players exported: the picker for them, and the page each becomes.
extension LibraryViewController {

    /// Opens Files for playlists alone. Closing it again says nothing about the person's music, unlike the picker of
    /// Add Music, so it is told apart in `documentPickerWasCancelled`.
    func importPlaylistTapped(presentingFrom presenter: UIViewController? = nil) {
        impactLight.impactOccurred()
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: PlaylistImporter.contentTypes)
        picker.allowsMultipleSelection = true
        picker.delegate = self
        playlistPicker = picker
        (presenter ?? self).present(picker, animated: true)
    }

    /// Imports playlists that came without music, and runs `finished` once the files are no longer needed.
    func importPlaylists(at urls: [URL], reportingIn host: UIView, finished: @escaping () -> Void) {
        Task {
            let report = await PlaylistImporter.save(
                alone: urls, show: { ToastView.showLive(ImportOutcomeCopy.scanning, in: host) }, hide: { $0.dismiss() }
            )
            finished()
            await Self.untilActive()
            show(report)
        }
    }

    /// Opens the playlist a file became, or the Playlists list for several, and says there what the person should know.
    func show(_ report: PlaylistImporter.Report) {
        guard report != PlaylistImporter.Report() else { return }
        viewModel.refreshPlaylists()
        for playlist in report.saved {
            NotificationCenter.default.post(name: PlaylistWriter.didChange, object: nil, userInfo: [PlaylistWriter.playlistIDKey: playlist.id])
        }
        let page = open(report.saved)
        if let toast = PlaylistImportCopy.toast(report) {
            UINotificationFeedbackGenerator().notificationOccurred(toast.kind.feedback)
            ToastView.show(toast.message, in: page, style: toast.kind.style)
        }
        show(PlaylistImportCopy.notices(report))
    }

    /// Answers the view of what it opened, or of what is on screen when there is nothing to open.
    private func open(_ playlists: [PlaylistImport.Saved]) -> UIView {
        let tabs = tabBarController as? AppTabBarController
        guard let first = playlists.first else { return tabs?.view ?? view }
        tabs?.onUncover?()
        guard playlists.count == 1 else {
            tabs?.showLibrary(.playlists)
            return view
        }
        let page = PlaylistDetailViewController(playlistId: first.id, playlistName: first.name)
        if let tabs {
            tabs.pushOnSelected(page)
        } else {
            navigationController?.pushViewController(page, animated: true)
        }
        return page.view
    }

    private func show(_ notices: [PlaylistImportCopy.Notice]) {
        guard let notice = notices.first else { return }
        let showsNext = { [weak self] in self?.show(Array(notices.dropFirst())) ?? () }
        withTopScreen { screen in
            let alert = UIAlertController(title: notice.title, message: notice.message, preferredStyle: .alert)
            if !notice.songs.isEmpty {
                alert.addAction(UIAlertAction(title: PlaylistImportCopy.copyList, style: .default) { _ in
                    UIPasteboard.general.string = notice.songs.joined(separator: "\n")
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    showsNext()
                })
            }
            let close = UIAlertAction(title: String(localized: "OK"), style: .cancel) { _ in showsNext() }
            alert.addAction(close)
            alert.preferredAction = close
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            screen.present(alert, animated: true)
        }
    }

    /// Hands `action` the screen on top of everything, once a sheet on its way out (the Files picker) has gone.
    func withTopScreen(_ action: @escaping (UIViewController) -> Void) {
        var top: UIViewController = tabBarController ?? self
        while let presented = top.presentedViewController {
            guard !presented.isBeingDismissed else {
                if let transition = presented.transitionCoordinator {
                    transition.animate(alongsideTransition: nil) { [weak self] _ in self?.withTopScreen(action) }
                } else {
                    DispatchQueue.main.async { [weak self] in self?.withTopScreen(action) }
                }
                return
            }
            top = presented
        }
        action(top)
    }
}

extension PlaylistImportCopy.Toast.Kind {

    fileprivate var style: ToastView.Style {
        switch self {
        case .added: .success
        case .nothingNew: .info
        case .failed: .error
        }
    }

    fileprivate var feedback: UINotificationFeedbackGenerator.FeedbackType {
        switch self {
        case .added: .success
        case .nothingNew: .warning
        case .failed: .error
        }
    }
}
