import Foundation
import UserNotifications

/// Withdraws scheduled notifications on a thread of its own. The removal is a
/// synchronous round trip to the notification daemon, which can take seconds
/// while that daemon is busy (it held a fresh install's main thread for eight),
/// and both schedulers run it on every activation. On the main thread that
/// freezes the app; on Swift's shared worker threads a few of them waiting at
/// once leave none for any other async work.
enum PendingNotifications {

    private nonisolated static let line = DispatchQueue(label: "com.midgarcorp.flaccy.pending-notifications", qos: .utility)

    nonisolated static func remove(withIdentifiers identifiers: [String]) async {
        await waitInLine {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
        }
    }

    /// Runs one blocking call at a time, in the order they came, and returns
    /// once this one has ended.
    nonisolated static func waitInLine(for call: @escaping @Sendable () -> Void) async {
        await withCheckedContinuation { continuation in
            line.async {
                call()
                continuation.resume()
            }
        }
    }
}
