import Foundation

/// A one-shot readiness signal shared by the display warm-up and the screens it
/// waits for: the Library's first snapshot and the Recap's first content apply.
@MainActor
final class DisplayWarmupSignal {

    private var signaled = false
    private var waiters: [UUID: CheckedContinuation<Bool, Never>] = [:]

    func signal() {
        guard !signaled else { return }
        signaled = true
        let pending = Array(waiters.values)
        waiters.removeAll()
        for waiter in pending { waiter.resume(returning: true) }
    }

    func wait(timeout: Duration) async -> Bool {
        if signaled { return true }
        let id = UUID()
        let resumed = await withCheckedContinuation { continuation in
            if signaled {
                continuation.resume(returning: true)
                return
            }
            waiters[id] = continuation
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: timeout)
                guard let self, let waiter = self.waiters.removeValue(forKey: id) else { return }
                waiter.resume(returning: false)
            }
        }
        return resumed
    }
}
