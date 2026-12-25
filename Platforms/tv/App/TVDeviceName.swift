import UIKit

/// What this Apple TV is called on the server and in Play On: the name the person gave it in its Settings, such as Living Room.
nonisolated enum TVDeviceName {

    private static let fallback = "Apple TV"
    private static let longest = 60

    static var current: String {
        let named = onMain { UIDevice.current.name }.trimmingCharacters(in: .whitespacesAndNewlines)
        return named.isEmpty ? fallback : String(named.prefix(longest))
    }

    private static func onMain<Value: Sendable>(_ read: @MainActor () -> Value) -> Value {
        if Thread.isMainThread { return MainActor.assumeIsolated(read) }
        return DispatchQueue.main.sync { MainActor.assumeIsolated(read) }
    }
}
