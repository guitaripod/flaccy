import Foundation

extension PlayOn {

    /// Where `enqueue` puts its songs.
    public enum Place: String, Sendable, Hashable {
        case next, last
    }

    /// A new queue for the device, or the first part of one when the music moves.
    public struct Load: Sendable, Hashable {
        public var transfer: String
        public var songs: [PlayOnSong]
        public var index: Int64
        public var positionMs: Int64
        public var play: Bool
        public var shuffle: Bool
        public var repeatMode: Repeat
        public var context: Context?
        public var more: Bool

        public init(
            transfer: String, songs: [PlayOnSong], index: Int64, positionMs: Int64, play: Bool, shuffle: Bool,
            repeatMode: Repeat, context: Context?, more: Bool
        ) {
            self.transfer = transfer
            self.songs = songs
            self.index = index
            self.positionMs = positionMs
            self.play = play
            self.shuffle = shuffle
            self.repeatMode = repeatMode
            self.context = context
            self.more = more
        }
    }

    /// The sleep timer asked for.
    public enum SleepRequest: Sendable, Hashable {
        case minutes(Int64)
        case endOfSong
        case cancel
    }

    /// The answer to a `load`.
    public struct Ack: Sendable, Hashable {
        public var transfer: String
        public var ok: Bool
        public var reason: String?
        public var missing: Int64

        public init(transfer: String, ok: Bool, reason: String?, missing: Int64) {
            self.transfer = transfer
            self.ok = ok
            self.reason = reason
            self.missing = missing
        }
    }

    /// One Play On command. Mirrors `play_on::command`.
    public enum Command: Sendable, Hashable {
        case refresh
        case play
        case pause
        case next
        case previous
        case seek(ms: Int64)
        case skip(ms: Int64)
        case volume(Double)
        case shuffle(on: Bool)
        case repeatMode(Repeat)
        case jump(index: Int64, queueId: String)
        case remove(index: Int64, queueId: String)
        case move(from: Int64, to: Int64, queueId: String)
        case clearUpNext
        case enqueue(songs: [PlayOnSong], place: Place)
        case load(Load)
        case extend(transfer: String, songs: [PlayOnSong], more: Bool)
        case handoff(to: String)
        case sleep(SleepRequest)
        case ack(Ack)

        /// The command's name on the wire.
        public var name: String {
            switch self {
            case .refresh: "playon.refresh"
            case .play: "playon.play"
            case .pause: "playon.pause"
            case .next: "playon.next"
            case .previous: "playon.previous"
            case .seek: "playon.seek"
            case .skip: "playon.skip"
            case .volume: "playon.volume"
            case .shuffle: "playon.shuffle"
            case .repeatMode: "playon.repeat"
            case .jump: "playon.jump"
            case .remove: "playon.remove"
            case .move: "playon.move"
            case .clearUpNext: "playon.clearUpNext"
            case .enqueue: "playon.enqueue"
            case .load: "playon.load"
            case .extend: "playon.extend"
            case .handoff: "playon.handoff"
            case .sleep: "playon.sleep"
            case .ack: "playon.ack"
            }
        }

        /// The command's arguments on the wire.
        public var args: PlayOnJSON {
            switch self {
            case .refresh, .play, .pause, .next, .previous, .clearUpNext:
                return .object([:])
            case .seek(let ms), .skip(let ms):
                return .object(["ms": .int(ms)])
            case .volume(let value):
                return .object(["value": .double((min(max(value, 0), 1) * 1000).rounded() / 1000)])
            case .shuffle(let on):
                return .object(["on": .bool(on)])
            case .repeatMode(let mode):
                return .object(["mode": .string(mode.rawValue)])
            case .jump(let index, let queueId), .remove(let index, let queueId):
                return .object(["index": .int(index), "queueId": .string(queueId)])
            case .move(let from, let to, let queueId):
                return .object(["from": .int(from), "to": .int(to), "queueId": .string(queueId)])
            case .enqueue(let songs, let place):
                return .object(["refs": PlayOnSong.json(songs), "place": .string(place.rawValue)])
            case .load(let load):
                return .object([
                    "transfer": .string(load.transfer), "refs": PlayOnSong.json(load.songs), "index": .int(load.index),
                    "positionMs": .int(load.positionMs), "play": .bool(load.play), "shuffle": .bool(load.shuffle),
                    "repeat": .string(load.repeatMode.rawValue), "context": load.context?.json ?? .null, "more": .bool(load.more),
                ])
            case .extend(let transfer, let songs, let more):
                return .object(["transfer": .string(transfer), "refs": PlayOnSong.json(songs), "more": .bool(more)])
            case .handoff(let to):
                return .object(["to": .string(to)])
            case .sleep(.minutes(let minutes)):
                return .object(["minutes": .int(minutes)])
            case .sleep(.endOfSong):
                return .object(["endOfSong": .bool(true)])
            case .sleep(.cancel):
                return .object(["cancel": .bool(true)])
            case .ack(let ack):
                return .object([
                    "transfer": .string(ack.transfer), "ok": .bool(ack.ok), "reason": ack.reason.map(PlayOnJSON.string) ?? .null,
                    "missing": .int(ack.missing),
                ])
            }
        }

        /// Reads a command by its name and arguments; `nil` for a name this client does not know or arguments that do not fit it.
        public init?(name: String, args: PlayOnJSON) {
            func text(_ key: String) -> String? { args[key].string.flatMap { $0.isEmpty ? nil : $0 } }
            func songs() -> [PlayOnSong]? {
                let found = PlayOnSong.songs(args["refs"])
                return found.isEmpty ? nil : found
            }
            switch name {
            case "playon.refresh": self = .refresh
            case "playon.play": self = .play
            case "playon.pause": self = .pause
            case "playon.next": self = .next
            case "playon.previous": self = .previous
            case "playon.clearUpNext": self = .clearUpNext
            case "playon.seek":
                guard let ms = args["ms"].int else { return nil }
                self = .seek(ms: max(ms, 0))
            case "playon.skip":
                guard let ms = args["ms"].int else { return nil }
                self = .skip(ms: ms)
            case "playon.volume":
                guard let value = args["value"].double else { return nil }
                self = .volume(min(max(value, 0), 1))
            case "playon.shuffle":
                guard let on = args["on"].bool else { return nil }
                self = .shuffle(on: on)
            case "playon.repeat":
                guard let mode = args["mode"].string.flatMap(Repeat.init(rawValue:)) else { return nil }
                self = .repeatMode(mode)
            case "playon.jump", "playon.remove":
                guard let index = args["index"].int, let queueId = text("queueId") else { return nil }
                self = name == "playon.jump" ? .jump(index: max(index, 0), queueId: queueId) : .remove(index: max(index, 0), queueId: queueId)
            case "playon.move":
                guard let from = args["from"].int, let to = args["to"].int, let queueId = text("queueId") else { return nil }
                self = .move(from: max(from, 0), to: max(to, 0), queueId: queueId)
            case "playon.enqueue":
                guard let songs = songs(), let place = args["place"].string.flatMap(Place.init(rawValue:)) else { return nil }
                self = .enqueue(songs: songs, place: place)
            case "playon.load":
                guard let transfer = text("transfer"), let songs = songs() else { return nil }
                self = .load(Load(
                    transfer: transfer, songs: songs, index: max(args["index"].int ?? 0, 0),
                    positionMs: max(args["positionMs"].int ?? 0, 0), play: args["play"].bool ?? true,
                    shuffle: args["shuffle"].bool ?? false,
                    repeatMode: args["repeat"].string.flatMap(Repeat.init(rawValue:)) ?? .off,
                    context: Context(json: args["context"]), more: args["more"].bool ?? false
                ))
            case "playon.extend":
                guard let transfer = text("transfer") else { return nil }
                self = .extend(transfer: transfer, songs: PlayOnSong.songs(args["refs"]), more: args["more"].bool ?? false)
            case "playon.handoff":
                guard let to = text("to") else { return nil }
                self = .handoff(to: to)
            case "playon.sleep":
                if args["cancel"].bool == true {
                    self = .sleep(.cancel)
                } else if args["endOfSong"].bool == true {
                    self = .sleep(.endOfSong)
                } else {
                    guard let minutes = args["minutes"].int, minutes > 0 else { return nil }
                    self = .sleep(.minutes(minutes))
                }
            case "playon.ack":
                guard let transfer = text("transfer"), let ok = args["ok"].bool else { return nil }
                self = .ack(Ack(transfer: transfer, ok: ok, reason: text("reason"), missing: max(args["missing"].int ?? 0, 0)))
            default:
                return nil
            }
        }

        /// The command frame that sends this command to device `to`.
        public func frame(to: String) -> PlayOnJSON {
            .object(["t": .string("command"), "to": .string(to), "name": .string(name), "args": args])
        }

        /// Whether the command changes what the device plays, as opposed to asking it something or answering.
        public var isControl: Bool {
            switch self {
            case .refresh, .ack: false
            default: true
            }
        }
    }

    /// A command another device sent this one.
    public struct Received: Sendable, Hashable {
        public var id: String
        public var from: String
        public var sentAt: Int64
        public var command: Command

        /// Reads a command frame; `nil` when it is not a Play On command this client knows.
        public init?(frame: PlayOnJSON) {
            guard frame["t"].string == "command", let name = frame["name"].string, name.hasPrefix(PlayOn.commandPrefix),
                  let from = frame["from"].string, !from.isEmpty, let command = Command(name: name, args: frame["args"])
            else { return nil }
            id = frame["id"].string ?? ""
            self.from = from
            sentAt = frame["sentAt"].int ?? 0
            self.command = command
        }
    }
}
