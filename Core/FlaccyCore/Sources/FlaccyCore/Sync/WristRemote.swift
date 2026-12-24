import Foundation

/// The person's devices as the Apple Watch shows and controls them. The watch has no channel to the Flaccy Server of its own:
/// it asks the iPhone, which answers from Play On and carries out what the wrist asks (messages under `SyncKeys.wristRemote`).
public enum WristRemote {

    /// One device, the iPhone itself among them.
    public struct Device: Codable, Sendable, Hashable, Identifiable {
        public var id: String
        public var name: String
        /// The word of a `PlayOn.Kind`, kept as a word so a newer iPhone can name a kind this watch does not know.
        public var kindWord: String
        public var isPhone: Bool
        public var hasMusic: Bool
        public var isPlaying: Bool
        public var title: String
        public var artist: String
        public var positionMs: Int64
        public var durationMs: Int64
        /// The device's level from 0 to 1, nil for one whose level only its own buttons change.
        public var volume: Double?

        public init(
            id: String, name: String, kind: PlayOn.Kind, isPhone: Bool = false, hasMusic: Bool = false, isPlaying: Bool = false,
            title: String = "", artist: String = "", positionMs: Int64 = 0, durationMs: Int64 = 0, volume: Double? = nil
        ) {
            self.id = id
            self.name = name
            kindWord = kind.rawValue
            self.isPhone = isPhone
            self.hasMusic = hasMusic
            self.isPlaying = isPlaying
            self.title = title
            self.artist = artist
            self.positionMs = positionMs
            self.durationMs = durationMs
            self.volume = volume
        }

        public var kind: PlayOn.Kind { PlayOn.Kind(word: kindWord) }

        /// Where it is in its song `elapsedMs` after the iPhone said so, never past the end.
        public func position(after elapsedMs: Int64) -> Int64 {
            let moved = max(positionMs + (isPlaying ? max(elapsedMs, 0) : 0), 0)
            return durationMs > 0 ? min(moved, durationMs) : moved
        }

        /// The device as it will be once it has done `action`, shown until the iPhone answers.
        public func expecting(_ action: Action) -> Device {
            var expected = self
            switch action {
            case .look, .move: break
            case .play: expected.isPlaying = hasMusic
            case .pause: expected.isPlaying = false
            case .next, .previous: expected.positionMs = 0
            case .seek(let ms): expected.positionMs = max(ms, 0)
            case .volume(let level): if volume != nil { expected.volume = min(max(level, 0), 1) }
            }
            return expected
        }
    }

    public enum Action: Codable, Sendable, Hashable {
        /// Only asks how the devices are.
        case look
        case play
        case pause
        case next
        case previous
        case seek(ms: Int64)
        case volume(Double)
        /// Moves the device's music to another, at the same place in the song.
        case move(to: String)
    }

    /// Why the iPhone could not do what the wrist asked.
    public enum Problem: String, Codable, Sendable, Hashable {
        case noServer
        case needsPro
        case trialEnded
        case serverUnreachable
        case deviceOffline
        case didNotMove
        case failed

        /// A word a newer iPhone sends that this watch does not know still means it did not work.
        public init(from decoder: any Decoder) throws {
            self = Problem(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .failed
        }
    }

    public struct Request: Codable, Sendable, Hashable {
        public var action: Action
        /// The device it is for, nil when it only looks.
        public var device: String?

        public init(_ action: Action, device: String? = nil) {
            self.action = action
            self.device = device
        }
    }

    public struct State: Codable, Sendable, Hashable {
        public var devices: [Device]
        public var problem: Problem?

        public init(devices: [Device] = [], problem: Problem? = nil) {
            self.devices = devices
            self.problem = problem
        }

        public subscript(id: String) -> Device? { devices.first { $0.id == id } }

        /// Everything with `device` as it will be once it has done `action`.
        public func expecting(_ action: Action, of device: String) -> State {
            var expected = self
            expected.devices = devices.map { $0.id == device ? $0.expecting(action) : $0 }
            return expected
        }
    }

    public static func encode(_ value: some Encodable) -> Data? {
        try? JSONEncoder().encode(value)
    }

    public static func decode<Value: Decodable>(_ type: Value.Type, from value: Any?) -> Value? {
        (value as? Data).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}
