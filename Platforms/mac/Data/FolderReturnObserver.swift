import AppKit
import FlaccyCore
import MidgarCore

/// Looks at the library folder for what `FolderWatcher` cannot hear of: what happened to a drive while it was plugged into
/// another computer, and what other computers change on a network drive. It says nothing unless something changed.
@MainActor
final class FolderReturnObserver {

    /// How long a drive that is back is given to come to itself.
    private static let settling: Duration = .seconds(2)
    /// How long a network folder that was looked at is taken to be the same.
    private static let networkPatience: Duration = .seconds(10 * 60)
    /// The pause between two looks while songs are still arriving, which no event would tell the end of.
    private static let arrivalPause: Duration = .seconds(15)

    private var observers: [NSObjectProtocol] = []
    private var look: Task<Void, Never>?
    private var lastLook = ContinuousClock.now

    func start() {
        observers = [
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didMountNotification, object: nil, queue: .main
            ) { [weak self] notification in
                let volume = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
                MainActor.assumeIsolated { self?.volumeDidMount(volume) }
            },
            NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.appDidBecomeActive() }
            },
        ]
    }

    private func volumeDidMount(_ volume: URL?) {
        guard let volume, LibraryRoot.shared.isOn(volume) else { return }
        MidgarLog.info("The drive with the library folder is back", category: .content)
        beginLook(after: Self.settling)
    }

    private func appDidBecomeActive() {
        guard look == nil, lastLook.duration(to: .now) > Self.networkPatience else { return }
        beginLook { LibraryRoot.shared.isOnNetworkDrive }
    }

    private func beginLook(after pause: Duration = .zero, if isWanted: @escaping @Sendable () -> Bool = { true }) {
        look?.cancel()
        look = Task {
            try? await Task.sleep(for: pause)
            if await DiskWork.run(isWanted) { await lookUntilNothingArrives() }
            if !Task.isCancelled { look = nil }
        }
    }

    private func lookUntilNothingArrives() async {
        while !Task.isCancelled {
            await Library.shared.rescanIfFolderChanged(checkingVersions: true)
            lastLook = .now
            guard Library.shared.isReceivingSongs else { return }
            try? await Task.sleep(for: Self.arrivalPause)
        }
    }
}
