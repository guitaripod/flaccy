import FlaccyCore
import Foundation

/// Turns a playlist's stored playhead into where a freshly built queue should
/// start, on the songs about to play rather than the playlist's stored order,
/// so a sorted or filtered page still resumes the right song.
public enum PlaylistResume {

    public struct Plan: Equatable, Sendable {
        public var index: Int
        public var offset: TimeInterval

        public init(index: Int, offset: TimeInterval) {
            self.index = index
            self.offset = offset
        }
    }

    public static func plan(head: PlaylistPlayhead, tracks: [Track]) -> Plan? {
        guard head.isValid, !tracks.isEmpty else { return nil }
        if let found = matchingTrack(head: head, tracks: tracks) {
            let durationMs = Int((tracks[found].duration * 1000).rounded())
            let offsetMs = head.resumeOffsetMs(isSameSong: true, durationMs: durationMs)
            return Plan(index: found, offset: Double(offsetMs) / 1000)
        }
        guard let index = head.clampedIndex(count: tracks.count) else { return nil }
        return Plan(index: index, offset: 0)
    }

    static func matchingTrack(head: PlaylistPlayhead, tracks: [Track]) -> Int? {
        let pairs = tracks.map { (artistKey: ListenHistory.artistKey($0.artist), titleKey: ListenHistory.titleKey($0.title)) }
        guard let keys = try? ServerCoreBridge.songKeys(pairs) else { return nil }
        return keys.firstIndex(of: head.songKey)
    }
}
