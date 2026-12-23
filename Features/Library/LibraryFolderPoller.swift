import Foundation

/// Keeps the library level with its folder while the app is on screen. Files
/// arrive from outside, over a cable, from the Files app or from a computer,
/// and iOS gives an app no notification for a change anywhere under Documents,
/// so the folder is looked at on a timer, more often while somebody is waiting
/// for their songs. The Mac watches it with FSEvents instead (`FolderWatcher`).
@MainActor
final class LibraryFolderPoller {

    nonisolated private static let interval: Duration = .seconds(30)
    nonisolated private static let eagerInterval: Duration = .seconds(5)

    private var task: Task<Void, Never>?

    /// Looks now, with the revision pass, then again and again. A start while
    /// running begins again, so coming back to the app always looks at once.
    func start() {
        stop()
        task = Task {
            var isFirstLook = true
            while !Task.isCancelled {
                let library = Library.shared
                let began = ContinuousClock.now
                await library.rescanIfFolderChanged(checkingVersions: isFirstLook)
                isFirstLook = false
                let pause = Self.pause(
                    afterLooking: began.duration(to: .now), isAwaitingSongs: library.isReceivingSongs || !library.holdsOwnMusic
                )
                try? await Task.sleep(for: pause)
            }
        }
    }

    /// How long until the next look. Somebody who has no songs of their own yet, or whose songs are on their way, sees them
    /// soon, but the looking never takes more than a tenth of the time.
    nonisolated static func pause(afterLooking took: Duration, isAwaitingSongs: Bool) -> Duration {
        isAwaitingSongs ? min(max(eagerInterval, took * 10), interval) : interval
    }

    /// Stops looking, for the background: music can keep the app running there
    /// with nobody to show a new song to.
    func stop() {
        task?.cancel()
        task = nil
    }
}
