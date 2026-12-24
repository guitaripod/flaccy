import AppKit

/// Downloads the songs of the list or album its button stands beside, and shows how far they have got.
///
/// A click downloads what is missing. While songs are on their way, or once they are all here, a click opens a menu to
/// pause, stop or remove them. The button is hidden while the list holds no song from a server.
@MainActor
final class MacDownloadControl {

    let button = GlassCapsuleButton(title: RemoteCopy.downloadAction, symbolName: "arrow.down.circle")
    /// Called when the button changed its width or was shown or hidden, for a header that shares its room out itself.
    var onChange: (() -> Void)?
    private let follower = RemoteDownloadFollower()
    private var reading: Task<Void, Never>?

    init() {
        button.isHidden = true
        button.onClick = { [weak self] in self?.clicked() }
        follower.onChange = { [weak self] in self?.draw($0) }
    }

    /// The songs on servers among these tracks, picked out off the main thread, since a list may be the whole library.
    func follow(_ tracks: [Track]) {
        follow {
            await Task.detached(priority: .userInitiated) { tracks.compactMap { $0.remoteSong?.path } }.value
        }
    }

    func follow(_ read: @escaping @MainActor () async -> [String]) {
        reading?.cancel()
        reading = Task { [weak self] in
            let paths = await read()
            guard !Task.isCancelled else { return }
            self?.follower.follow(paths)
        }
    }

    private func clicked() {
        if case .download = follower.offer {
            MacRemoteDownloadActions.download(paths: follower.paths, in: button.window)
        } else {
            MacRemoteDownloadActions.menu(for: follower.offer, paths: follower.paths, window: button.window)
                .popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
        }
    }

    private func draw(_ offer: RemoteDownloadOffer) {
        button.title = offer.title
        button.symbol = offer.symbol.map { MacSymbolImage.image($0, accessibilityDescription: nil) }
            ?? offer.fraction.map { DownloadRing.image(fraction: $0, side: 14) }
        button.setAccessibilityLabel(offer.spokenLabel)
        button.setAccessibilityValue(offer.spokenValue)
        button.isHidden = offer == .nothing
        onChange?()
    }
}
