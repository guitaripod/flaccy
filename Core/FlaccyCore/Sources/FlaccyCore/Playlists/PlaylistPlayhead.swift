import Foundation

/// Where a playlist was left, the same on every client that plays it: the
/// song, its place in the playlist, how far into it, whether it is still
/// playing, and which device wrote it. Stored in Flaccy Server as the scalar
/// `pref/playlist/<playlist id>` and in each library beside the playlist
/// itself, so a playlist resumes where it was left even with no server.
public struct PlaylistPlayhead: Codable, Equatable, Hashable, Sendable {

    public enum State: String, Codable, Sendable {
        case playing
        case paused
    }

    public static let scalarPrefix = "pref/playlist/"

    /// A playhead this fresh that says it is playing is what another client
    /// shows as playing now, rather than as somewhere to continue.
    public static let playingNowWindowMs: Int64 = 120_000

    /// A resumed song starts no later than this before its end, so a
    /// playhead written at the last second does not skip to the next song.
    public static let endGuardMs = 3_000

    public static let maximumOffsetMs = 24 * 60 * 60 * 1_000
    public static let maximumIndex = 1_000_000
    public static let maximumDeviceBytes = 80
    public static let maximumEntryBytes = 64

    public var entry: String?
    public var songKey: String
    public var index: Int
    public var offsetMs: Int
    public var state: State
    public var device: String
    public var updatedAt: Int64

    public init(
        entry: String? = nil,
        songKey: String,
        index: Int,
        offsetMs: Int,
        state: State,
        device: String,
        updatedAt: Int64
    ) {
        self.entry = entry
        self.songKey = songKey
        self.index = index
        self.offsetMs = offsetMs
        self.state = state
        self.device = device
        self.updatedAt = updatedAt
    }

    public var isValid: Bool {
        let named = device.trimmingCharacters(in: .whitespacesAndNewlines)
        return ServerScalarRules.isSongKey(songKey)
            && index >= 0 && index < Self.maximumIndex
            && offsetMs >= 0 && offsetMs <= Self.maximumOffsetMs
            && updatedAt > 0
            && !named.isEmpty && named.utf8.count <= Self.maximumDeviceBytes
            && (entry.map { $0.utf8.count <= Self.maximumEntryBytes } ?? true)
    }

    public func isPlayingNow(nowMs: Int64) -> Bool {
        state == .playing
            && updatedAt <= nowMs + 60_000
            && nowMs - updatedAt <= Self.playingNowWindowMs
    }

    /// The index to resume at: the entry the writer named, then the song it
    /// named, then the place it held while the playlist was shorter.
    public func resumeIndex(songKeys: [String], entryIDs: [String?] = []) -> Int? {
        if let entry, entryIDs.count == songKeys.count, let found = entryIDs.firstIndex(where: { $0 == entry }) {
            return found
        }
        if let found = songKeys.firstIndex(of: songKey) {
            return found
        }
        return clampedIndex(count: songKeys.count)
    }

    public func clampedIndex(count: Int) -> Int? {
        guard count > 0 else { return nil }
        return min(max(index, 0), count - 1)
    }

    /// How far into the song to start. Only the song the playhead names keeps
    /// its offset, and never close enough to the end to skip it.
    public func resumeOffsetMs(isSameSong: Bool, durationMs: Int) -> Int {
        guard isSameSong else { return 0 }
        let restingPlace = max(0, durationMs - Self.endGuardMs)
        return min(offsetMs, restingPlace)
    }

    public static func scalarKey(playlistSyncID: String) -> String {
        "\(scalarPrefix)\(playlistSyncID)"
    }

    public var json: ServerJSON? {
        guard let data = try? JSONEncoder().encode(self), let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return ServerJSON(text: text)
    }

    public init?(_ value: ServerJSON) {
        guard let text = value.text, let data = text.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(PlaylistPlayhead.self, from: data) else {
            return nil
        }
        self = decoded
    }
}
