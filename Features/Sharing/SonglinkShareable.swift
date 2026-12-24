import UIKit
import ObjectiveC

protocol SonglinkShareable: UIViewController {}

private final class SonglinkLookupHandle {
    let task: Task<Void, Never>

    init(task: Task<Void, Never>) {
        self.task = task
    }

    func cancel() {
        task.cancel()
    }

    deinit {
        task.cancel()
    }
}

private final class SonglinkLoadingOverlay: UIView {
    var onCancelTap: (() -> Void)?

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        onCancelTap?()
    }

    func dismiss() {
        onCancelTap = nil
        UIView.animate(withDuration: 0.2) {
            self.alpha = 0
        } completion: { _ in
            self.removeFromSuperview()
        }
    }
}

private var songlinkLookupHandleKey: UInt8 = 0

extension SonglinkShareable {

    func shareTrackViaSonglink(_ track: Track, from sourceView: UIView) {
        startSonglinkLookup(
            artwork: track.artwork,
            subtitle: track.albumTitle,
            track: track,
            album: nil,
            sourceView: sourceView
        ) {
            await SonglinkService.shared.lookup(title: track.title, artist: track.artist)
        }
    }

    func shareAlbumViaSonglink(_ album: Album, from sourceView: UIView) {
        startSonglinkLookup(
            artwork: album.artwork,
            subtitle: albumSubtitle(album),
            track: nil,
            album: album,
            sourceView: sourceView
        ) {
            await SonglinkService.shared.lookupAlbum(title: album.title, artist: album.artist)
        }
    }

    private func albumSubtitle(_ album: Album) -> String {
        let songs = String(localized: "\(album.tracks.count) songs")
        return [album.year, songs].compactMap { $0 }.joined(separator: " · ")
    }

    private var songlinkLookupHandle: SonglinkLookupHandle? {
        get { objc_getAssociatedObject(self, &songlinkLookupHandleKey) as? SonglinkLookupHandle }
        set { objc_setAssociatedObject(self, &songlinkLookupHandleKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }

    /// Cancels any in-flight lookup, then runs a new one behind a tap-to-cancel
    /// loading overlay without retaining the presenting view controller.
    private func startSonglinkLookup(
        artwork: PlatformImage?,
        subtitle: String?,
        track: Track?,
        album: Album?,
        sourceView: UIView,
        lookup: @escaping () async -> SonglinkOutcome
    ) {
        songlinkLookupHandle?.cancel()
        let overlay = showSonglinkLoading()
        let task = Task { [weak self, weak sourceView] in
            let outcome = await lookup()
            overlay.dismiss()
            guard !Task.isCancelled, let self else { return }
            guard let result = outcome.result, let link = FlaccyLink(url: result.pageURL) else {
                if let sourceView, let message = outcome.failureMessage(title: track?.title ?? album?.title ?? "") {
                    ToastView.show(message, in: sourceView, style: .error)
                }
                return
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            self.presentStreamingLinks(
                FlaccyShareContent(
                    link: link,
                    title: result.title,
                    artist: result.artist,
                    subtitle: subtitle,
                    artwork: artwork,
                    artworkURL: nil,
                    platformLinks: result.platformLinks,
                    libraryTrack: track,
                    libraryAlbum: album
                )
            )
        }
        let handle = SonglinkLookupHandle(task: task)
        overlay.onCancelTap = { [weak overlay] in
            handle.cancel()
            overlay?.dismiss()
        }
        songlinkLookupHandle = handle
    }

    private func showSonglinkLoading() -> SonglinkLoadingOverlay {
        let overlay = SonglinkLoadingOverlay()
        overlay.translatesAutoresizingMaskIntoConstraints = false

        let blur = LiquidGlass.view(cornerRadius: 14)
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.isUserInteractionEnabled = false

        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()

        let label = UILabel()
        label.text = String(localized: "Finding links\u{2026}")
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .flaccySecondaryLabel

        let hint = UILabel()
        hint.text = String(localized: "Tap to cancel")
        hint.font = .systemFont(ofSize: 11, weight: .regular)
        hint.textColor = .flaccySecondaryLabel

        let textStack = UIStackView(arrangedSubviews: [label, hint])
        textStack.axis = .vertical
        textStack.spacing = 2

        let stack = UIStackView(arrangedSubviews: [spinner, textStack])
        stack.spacing = 10
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false

        blur.contentView.addSubview(stack)
        overlay.addSubview(blur)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: blur.contentView.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor, constant: -14),
            stack.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor, constant: -20),
            blur.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            blur.centerYAnchor.constraint(equalTo: overlay.centerYAnchor),
        ])

        view.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.topAnchor.constraint(equalTo: view.topAnchor),
            overlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            overlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        overlay.alpha = 0
        UIView.animate(withDuration: 0.2) { overlay.alpha = 1 }

        return overlay
    }

    private func presentStreamingLinks(_ content: FlaccyShareContent) {
        let vc = StreamingLinksViewController(content: content)
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .pageSheet
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }

        var presenter: UIViewController = self
        while let presented = presenter.presentedViewController {
            presenter = presented
        }
        presenter.present(nav, animated: true)
    }
}
