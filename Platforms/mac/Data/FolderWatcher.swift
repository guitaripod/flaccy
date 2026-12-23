import CoreServices
import FlaccyCore
import Foundation
import MidgarCore

/// FSEvents watcher over the library root. A copy of an album arrives as dozens
/// of file events spread over seconds, so the folder is let come to rest first,
/// as far as `FolderPatience` goes, and a generation counter makes a restart
/// drop any change callback that was already in flight for the old root.
final class FolderWatcher {

    /// Created by `start` and released by `tearDownStream`, which only `stop` and `deinit` call, never at the same time as
    /// each other or as `start`: a deinit runs when nothing else holds the watcher.
    nonisolated(unsafe) private var stream: FSEventStreamRef?
    private var debounceTask: Task<Void, Never>?
    private var patience = FolderPatience()
    private var generation = 0

    /// Hears whether the folder is still changing, so that what was written a moment ago is better left for the next call,
    /// which always comes.
    var onChange: ((Bool) -> Void)?

    func start(watching url: URL) {
        stop()
        patience = FolderPatience()
        generation += 1
        let currentGeneration = generation

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.scheduleChange() }
        }
        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            [url.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.5,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagIgnoreSelf)
        ) else {
            MidgarLog.error("FSEventStreamCreate failed for \(url.path)", category: .content)
            return
        }
        FSEventStreamSetDispatchQueue(created, .main)
        FSEventStreamStart(created)
        stream = created
        MidgarLog.info("Watching library folder \(url.path) (generation \(currentGeneration))", category: .content)
    }

    func stop() {
        debounceTask?.cancel()
        debounceTask = nil
        tearDownStream()
    }

    deinit {
        tearDownStream()
    }

    nonisolated private func tearDownStream() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func scheduleChange() {
        let scheduledGeneration = generation
        let due = patience.changed(at: .now)
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(until: due, clock: .continuous)
            guard !Task.isCancelled, let self, self.generation == scheduledGeneration else { return }
            let isStillChanging = self.patience.isStillChanging(at: .now)
            MidgarLog.info("Library folder \(isStillChanging ? "is changing" : "changed"), triggering rescan", category: .content)
            self.onChange?(isStillChanging)
            if isStillChanging { self.scheduleChange() }
        }
    }
}
