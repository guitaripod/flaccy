import Foundation

/// Knows what the Download button beside a list of songs has to say, and says when that changes: the list is another
/// one, songs arrive or are removed, or the queue pauses, waits or goes on.
@MainActor
final class RemoteDownloadFollower {

    /// Called when there is something else to offer, `.nothing` included.
    var onChange: ((RemoteDownloadOffer) -> Void)?

    private(set) var offer: RemoteDownloadOffer = .nothing
    private(set) var paths: [String] = []
    private var count: Task<Void, Never>?
    private var countsAgain = false

    private static let shortestWait: Duration = .milliseconds(250)

    init() {
        for name in [RemoteDownloadQueue.didChange, RemoteAvailability.didChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: name, object: nil)
        }
    }

    /// The songs it is about; the ones stored in the library folder are left out by the caller.
    func follow(_ paths: [String]) {
        guard paths != self.paths else { return }
        self.paths = paths
        refresh()
    }

    /// Counts again, at most four times a second however fast songs arrive.
    @objc private func refresh() {
        guard count == nil else {
            countsAgain = true
            return
        }
        count = Task { [weak self] in
            while let self {
                countsAgain = false
                let asked = paths
                let next = await RemoteDownloadOffer.of(asked)
                if asked == paths { show(next) } else { countsAgain = true }
                try? await Task.sleep(for: Self.shortestWait)
                guard countsAgain else { break }
            }
            self?.count = nil
        }
    }

    private func show(_ next: RemoteDownloadOffer) {
        guard next != offer else { return }
        offer = next
        onChange?(next)
    }
}
