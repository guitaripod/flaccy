import Foundation

/// Runs work that waits for a disk away from the threads Swift's tasks share. There is one of those for each core, so a network
/// drive that went quiet would hold them all, the timer of a `Deadline` among them, and with them everything the app does in the
/// background.
public enum DiskWork {

    private static let queue = DispatchQueue(label: "cc.midgarcorp.flaccy.disk", attributes: .concurrent)

    public static func run<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }

    /// The same for a caller that cannot suspend, which waits `patience` seconds at most. An answer that takes longer goes to
    /// `late` instead.
    public static func run<Value: Sendable>(
        waitingAtMost patience: TimeInterval, _ work: @escaping @Sendable () -> Value, late: @escaping @Sendable (Value) -> Void
    ) -> Value? {
        let awaited = Awaited<Value>()
        queue.async(qos: .userInitiated, flags: .enforceQoS) {
            let value = work()
            if !awaited.give(value) { late(value) }
        }
        return awaited.take(within: patience)
    }

    /// An answer somebody waits for, though not for ever.
    private final class Awaited<Value: Sendable>: @unchecked Sendable {

        private let condition = NSCondition()
        private var value: Value?
        private var isGivenUp = false

        /// False when nobody waits for it any more.
        func give(_ value: Value) -> Bool {
            condition.lock()
            defer { condition.unlock() }
            guard !isGivenUp else { return false }
            self.value = value
            condition.signal()
            return true
        }

        func take(within patience: TimeInterval) -> Value? {
            let end = Date(timeIntervalSinceNow: patience)
            condition.lock()
            defer { condition.unlock() }
            while value == nil, condition.wait(until: end) {}
            isGivenUp = value == nil
            return value
        }
    }
}
