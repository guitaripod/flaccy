import Foundation

/// Hands import progress to the main actor at most every 150 ms, plus the
/// moments that must never be dropped, so a folder of small files copied from
/// a fast disk cannot flood the main queue with label updates.
nonisolated final class ImportProgressReporter: @unchecked Sendable {
    private let deliver: @MainActor @Sendable (LibraryImportProgress) -> Void
    private var lastDelivery: ContinuousClock.Instant?

    init(deliver: @escaping @MainActor @Sendable (LibraryImportProgress) -> Void) {
        self.deliver = deliver
    }

    func report(_ progress: LibraryImportProgress, force: Bool) {
        let now = ContinuousClock.now
        if !force, let lastDelivery, now - lastDelivery < .milliseconds(150) { return }
        lastDelivery = now
        let deliver = deliver
        DispatchQueue.main.async {
            MainActor.assumeIsolated { deliver(progress) }
        }
    }
}
