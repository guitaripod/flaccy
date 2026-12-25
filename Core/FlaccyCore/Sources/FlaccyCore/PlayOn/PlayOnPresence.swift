import Foundation

/// What a device says about itself on the live channel (docs/server/PROTOCOL.md section 9.1). Mirrors `play_on::presence`.
public enum PlayOn {
    /// The version of `now` this client writes.
    public static let nowVersion: Int64 = 1
    /// How many upcoming songs `now` carries at most.
    public static let nextLimit = 20
    /// The largest `now` the server relays.
    public static let nowLimitBytes = 16 * 1024
    /// How often a playing device repeats its presence when nothing changed.
    public static let heartbeatMs: Int64 = 30_000
    /// The prefix of every Play On command name.
    public static let commandPrefix = "playon."

    /// What a device is doing.
    public enum State: String, Sendable, Hashable {
        case playing, paused, idle, offline

        /// Reads the word a presence frame carries; a word this client does not know means the device is there but quiet.
        public init(word: String) {
            self = State(rawValue: word) ?? .idle
        }
    }

    /// What sort of device it is.
    public enum Kind: String, Sendable, Hashable {
        case iphone, ipad, mac, tv, linux, other

        public init(word: String) {
            self = Kind(rawValue: word) ?? .other
        }
    }

    /// How the queue repeats.
    public enum Repeat: String, Sendable, Hashable {
        case off, all, one
    }

    /// Where the queue came from, as "Playing from" names it.
    public struct Context: Sendable, Hashable {
        public var kind: String
        public var title: String

        public init(kind: String, title: String) {
            self.kind = kind
            self.title = title
        }

        init?(json: PlayOnJSON) {
            guard json.isObject else { return nil }
            self.init(kind: json["kind"].string ?? "", title: json["title"].string ?? "")
        }

        var json: PlayOnJSON { .object(["kind": .string(kind), "title": .string(title)]) }
    }

    /// The device's sleep timer.
    public enum Sleep: Sendable, Hashable {
        /// It stops at this moment, in Unix milliseconds of the server's clock.
        case endsAt(Int64)
        /// It stops when the song ends.
        case endOfSong

        init?(json: PlayOnJSON) {
            if json["endOfSong"].bool == true {
                self = .endOfSong
            } else if let at = json["endsAtMs"].int {
                self = .endsAt(at)
            } else {
                return nil
            }
        }

        var json: PlayOnJSON {
            switch self {
            case .endsAt(let at): .object(["endsAtMs": .int(at)])
            case .endOfSong: .object(["endOfSong": .bool(true)])
            }
        }
    }

    /// Everything a controller shows about a device besides its song and position.
    public struct Now: Sendable, Hashable {
        public var name = ""
        public var kind: Kind?
        public var durationMs: Int64 = 0
        public var volume: Double?
        public var shuffle = false
        public var repeatMode: Repeat = .off
        public var queueId = ""
        public var rev: Int64 = 0
        public var index: Int64 = 0
        public var count: Int64 = 0
        public var next: [PlayOnSong] = []
        public var context: Context?
        public var format: String?
        public var sleep: Sleep?
        public var caps: [String] = []

        public init() {}

        /// Reads `now`; anything missing takes its default and words this client does not know are ignored.
        public init?(json: PlayOnJSON) {
            guard json.isObject else { return nil }
            name = json["name"].string ?? ""
            kind = json["kind"].string.map(Kind.init(word:))
            durationMs = max(json["durationMs"].int ?? 0, 0)
            volume = json["volume"].double.map { min(max($0, 0), 1) }
            shuffle = json["shuffle"].bool ?? false
            repeatMode = json["repeat"].string.flatMap(Repeat.init(rawValue:)) ?? .off
            queueId = json["queueId"].string ?? ""
            rev = json["rev"].int ?? 0
            index = max(json["index"].int ?? 0, 0)
            count = max(json["count"].int ?? 0, 0)
            next = PlayOnSong.songs(json["next"])
            context = Context(json: json["context"])
            format = json["format"].string.flatMap { $0.isEmpty ? nil : $0 }
            sleep = Sleep(json: json["sleep"])
            caps = (json["caps"].array ?? []).compactMap(\.string)
        }

        public var json: PlayOnJSON {
            var object: [String: PlayOnJSON] = [
                "v": .int(PlayOn.nowVersion), "name": .string(name), "kind": .string((kind ?? .other).rawValue),
                "durationMs": .int(durationMs), "shuffle": .bool(shuffle), "repeat": .string(repeatMode.rawValue),
                "queueId": .string(queueId), "rev": .int(rev), "index": .int(index), "count": .int(count),
                "next": PlayOnSong.json(next), "sleep": sleep?.json ?? .null, "caps": .array(caps.map(PlayOnJSON.string)),
            ]
            if let volume { object["volume"] = .double((min(max(volume, 0), 1) * 1000).rounded() / 1000) }
            if let context { object["context"] = context.json }
            if let format { object["format"] = .string(format) }
            return .object(object)
        }

        /// Whether the device lets another device do `cap`.
        public func can(_ cap: String) -> Bool { caps.contains(cap) }

        /// `now` cut to fit what the server relays: at most `nextLimit` songs after the current one, and fewer, dropped from
        /// the end, until its weight is within `nowLimitBytes` less a kilobyte for the frame around it.
        public var fitted: Now {
            var fitted = self
            fitted.next = Array(fitted.next.prefix(PlayOn.nextLimit))
            while !fitted.next.isEmpty, fitted.weight > PlayOn.nowLimitBytes - 1024 {
                fitted.next.removeLast()
            }
            return fitted
        }

        /// What `now` costs, counted like `PlayOnSong.weight`: 512 for its keys, numbers and punctuation, its texts, and its songs.
        public var weight: Int {
            let texts = [name, queueId, format, context?.kind, context?.title].compactMap { $0 }
            return 512 + texts.map(PlayOnSong.textWeight).reduce(0, +) + caps.map { $0.utf8.count + 3 }.reduce(0, +)
                + next.map { $0.weight + 1 }.reduce(0, +)
        }
    }

    /// One device's presence as the server relayed it.
    public struct Presence: Sendable, Hashable {
        public var device: String
        public var state: State
        public var song: PlayOnSong?
        public var positionMs: Int64
        public var at: Int64
        public var now: Now?

        public init(device: String, state: State, song: PlayOnSong?, positionMs: Int64, at: Int64, now: Now?) {
            self.device = device
            self.state = state
            self.song = song
            self.positionMs = positionMs
            self.at = at
            self.now = now
        }

        /// Reads a presence frame; `nil` when it is not one or names no device.
        public init?(frame: PlayOnJSON) {
            guard frame["t"].string == "presence", let device = frame["device"].string, !device.isEmpty else { return nil }
            self.init(
                device: device,
                state: State(word: frame["state"].string ?? ""),
                song: PlayOnSong(json: frame["ref"]),
                positionMs: max(frame["positionMs"].int ?? 0, 0),
                at: frame["at"].int ?? 0,
                now: Now(json: frame["now"])
            )
        }
    }

    /// The presence frame this device sends, with `now` fitted to what the server relays.
    public static func presenceFrame(state: State, song: PlayOnSong?, positionMs: Int64, now: Now) -> PlayOnJSON {
        .object([
            "t": .string("presence"), "state": .string(state.rawValue), "ref": song?.json ?? .null,
            "positionMs": .int(max(positionMs, 0)), "now": now.fitted.json,
        ])
    }
}
