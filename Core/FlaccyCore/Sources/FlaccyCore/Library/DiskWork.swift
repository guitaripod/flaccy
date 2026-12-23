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
}
