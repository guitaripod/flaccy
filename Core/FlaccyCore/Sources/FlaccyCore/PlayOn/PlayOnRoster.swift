import Foundation

extension PlayOn {

    /// The server's clock as this device can tell it: its own clock plus the largest `at − received` seen since the channel
    /// opened. A frame can only arrive after the server stamped it, so the largest difference is the closest to the truth.
    public struct Clock: Sendable, Hashable {
        private var offsetMs: Int64?

        public init() {}

        /// Learns from a frame stamped `at` by the server and received at `receivedMs` on this device's clock.
        public mutating func observe(at: Int64, receivedMs: Int64) {
            guard at > 0 else { return }
            let sample = at - receivedMs
            offsetMs = offsetMs.map { max($0, sample) } ?? sample
        }

        /// The server's time when this device's clock reads `localMs`.
        public func serverNow(localMs: Int64) -> Int64 {
            localMs + (offsetMs ?? 0)
        }

        public mutating func reset() {
            offsetMs = nil
        }
    }

    /// One of the person's other devices.
    public struct Device: Sendable, Hashable, Identifiable {
        public var id: String
        public var state: State
        public var song: PlayOnSong?
        public var positionMs: Int64
        public var at: Int64
        public var now: Now?

        public init(id: String, state: State, song: PlayOnSong?, positionMs: Int64, at: Int64, now: Now?) {
            self.id = id
            self.state = state
            self.song = song
            self.positionMs = positionMs
            self.at = at
            self.now = now
        }

        /// The song's length, from `now` or else the song itself.
        public var durationMs: Int64 {
            if let duration = now?.durationMs, duration > 0 { return duration }
            return song?.durationMs ?? 0
        }

        /// Where it is in its song when the server's clock reads `serverNow`: moving on from the last report while it plays,
        /// never past the end of the song.
        public func position(atServer serverNow: Int64) -> Int64 {
            let moved = state == .playing ? positionMs + max(serverNow - at, 0) : positionMs
            let duration = durationMs
            return duration > 0 ? min(max(moved, 0), duration) : max(moved, 0)
        }

        /// The name it gave, empty from a server that does not relay `now`.
        public var name: String { now?.name ?? "" }

        public var kind: Kind { now?.kind ?? .other }

        fileprivate var rank: Int {
            switch state {
            case .playing: 0
            case .paused: 1
            case .idle, .offline: 2
            }
        }
    }

    /// The person's other devices that have a channel open. Mirrors `play_on::roster`.
    public struct Roster: Sendable {
        private var devices: [String: Device] = [:]
        public var clock = Clock()

        public init() {}

        /// Takes in a presence frame received at `receivedMs`. An offline device leaves the roster, and a frame older than the
        /// one already held (a replay arriving after a live frame) changes nothing. True when the roster changed.
        @discardableResult
        public mutating func apply(_ presence: Presence, receivedMs: Int64) -> Bool {
            clock.observe(at: presence.at, receivedMs: receivedMs)
            if presence.state == .offline {
                return devices.removeValue(forKey: presence.device) != nil
            }
            if let held = devices[presence.device], presence.at < held.at { return false }
            devices[presence.device] = Device(
                id: presence.device, state: presence.state, song: presence.song, positionMs: presence.positionMs,
                at: presence.at, now: presence.now
            )
            return true
        }

        /// The devices in the order a list shows them: playing first, then paused, then the quiet ones, each by name.
        public var ordered: [Device] {
            devices.values.sorted { a, b in
                if a.rank != b.rank { return a.rank < b.rank }
                let nameA = a.name.lowercased()
                let nameB = b.name.lowercased()
                if nameA != nameB { return Self.precedes(nameA, nameB) }
                return Self.precedes(a.id, b.id)
            }
        }

        /// Orders two texts by their Unicode scalars, the way Rust compares strings, so both clients list devices alike.
        private static func precedes(_ a: String, _ b: String) -> Bool {
            a.unicodeScalars.lexicographicallyPrecedes(b.unicodeScalars)
        }

        public subscript(id: String) -> Device? { devices[id] }

        public var isEmpty: Bool { devices.isEmpty }

        /// Forgets every device and the clock, for a channel that closed.
        public mutating func clear() {
            devices.removeAll()
            clock.reset()
        }

        /// Forgets every device but `device` and keeps the clock, for a channel let go on purpose that opens again: an iPhone
        /// that controls another device goes on showing its song while it is locked. Linux never lets its channel go.
        public mutating func keep(only device: String) {
            devices = devices.filter { $0.key == device }
        }
    }
}

extension PlayOn {

    /// What choosing a device in the Play On list does. `driven` is the device whose music the person sees, this one or the one it
    /// controls, and `chosen` the device they picked: music that plays moves, paused music moves only to a device that has none,
    /// and otherwise the person takes control of the chosen device as it is. Mirrors `play_on::Choice`.
    public enum Choice: String, Sendable, Hashable {
        case move
        case control
        case stay

        public static func of(driven: State, chosen: State, sameDevice: Bool) -> Choice {
            if sameDevice { return .stay }
            switch driven {
            case .playing: return .move
            case .paused where chosen == .idle: return .move
            default: return .control
            }
        }
    }
}
