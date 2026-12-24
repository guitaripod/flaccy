import FlaccyCore
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Keeps the app running while songs download: on iPhone and iPad through the time the system gives for work the
/// person leaves behind, with its own progress and Stop, and on the Mac by not letting the app nap.
@MainActor
final class DownloadHold {

    /// Called when the app is out of sight and may not go on.
    var onExpiry: (() -> Void)?

    #if canImport(UIKit)
    private let work: ContinuedWork

    init(work: ContinuedWork = .downloads) {
        self.work = work
        work.onExpiration = { [weak self] expiry in self?.expired(expiry) }
    }

    func follow(_ standing: RemoteDownloadQueue.Standing, done: Int, total: Int) {
        switch standing {
        case .downloading:
            if !work.isRunning, UIApplication.shared.applicationState != .background { work.begin(total: total) }
            work.update(completed: done, total: total)
        case .waitingForConnection:
            work.update(completed: done, total: total)
        case .idle, .paused, .stuck:
            work.finish()
        }
    }

    /// In front of the person the songs simply carry on, and music that plays keeps the app running past the short
    /// time a plain background task has.
    private func expired(_ expiry: ContinuedWork.Expiry) {
        guard UIApplication.shared.applicationState != .active else { return }
        if expiry == .gracePeriod, AudioPlayer.shared.isPlaying { return }
        onExpiry?()
    }
    #else
    private var activity: NSObjectProtocol?

    func follow(_ standing: RemoteDownloadQueue.Standing, done: Int, total: Int) {
        if standing == .downloading {
            activity = activity ?? ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Downloading songs"
            )
        } else if let held = activity {
            ProcessInfo.processInfo.endActivity(held)
            activity = nil
        }
    }
    #endif
}
