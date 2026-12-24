#if os(iOS)
import ActivityKit
import Foundation

/// The lock screen and the Dynamic Island as a remote, there while this iPhone or iPad controls the music on another device.
nonisolated struct PlayOnActivityAttributes: ActivityAttributes {

    nonisolated struct ContentState: Codable, Hashable, Sendable {
        var device: String
        var symbol: String
        var title: String
        var artist: String
        var artworkFile: String?
        var isPlaying: Bool
    }
}
#endif
