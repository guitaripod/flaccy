import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Says how the downloads went once the last one is dealt with, wherever in the app the person is by then.
@MainActor
enum RemoteDownloadAnnouncer {

    private static var observer: NSObjectProtocol?

    static func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: RemoteDownloadQueue.didSettle, object: RemoteDownloadQueue.shared, queue: .main
        ) { note in
            guard let outcome = note.userInfo?[RemoteDownloadQueue.outcomeKey] as? RemoteDownloadQueue.Outcome else { return }
            MainActor.assumeIsolated { say(outcome) }
        }
    }

    private static func say(_ outcome: RemoteDownloadQueue.Outcome) {
        guard let window = AudioPlayer.frontWindow else { return }
        let failed = outcome.reason != nil
        let message = outcome.reason.map {
            RemoteCopy.downloadFailed(done: outcome.downloaded, total: outcome.total, reason: $0)
        } ?? RemoteCopy.downloaded(outcome.downloaded)
        #if os(tvOS)
        TVRouter.shared.toast(message, style: failed ? .error : .success)
        #elseif canImport(UIKit)
        UINotificationFeedbackGenerator().notificationOccurred(failed ? .error : .success)
        ToastView.show(message, in: window, style: failed ? .error : .success)
        #else
        MacToast.show(message, style: failed ? .error : .success, in: window)
        #endif
    }
}
