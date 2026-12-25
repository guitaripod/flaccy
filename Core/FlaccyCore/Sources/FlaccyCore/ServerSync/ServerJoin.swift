import Foundation

/// The body of `POST /devices/requests`: a device without a code asks to be let in (docs/server/PROTOCOL.md section 3.5).
public struct ServerJoinAsk: Hashable, Sendable, Codable {
    public var name: String
    public var platform: String

    public init(name: String, platform: String) {
        self.name = name
        self.platform = platform
    }
}

/// The server's answer to a question: the code both screens show, and the secret that becomes this device's token once a
/// person allows it. Keep the secret out of logs, like the token it turns into.
public struct ServerJoinTicket: Hashable, Sendable, Codable, CustomStringConvertible {
    public var request: String
    public var secret: String
    public var code: String
    public var expiresAtMs: Int64
    public var serverTimeMs: Int64

    public init(request: String, secret: String, code: String, expiresAtMs: Int64, serverTimeMs: Int64) {
        self.request = request
        self.secret = secret
        self.code = code
        self.expiresAtMs = expiresAtMs
        self.serverTimeMs = serverTimeMs
    }

    /// How long the server keeps the question open, by its own clock.
    public var secondsLeft: Double {
        max(0, Double(expiresAtMs - serverTimeMs) / 1000)
    }

    public var description: String {
        "ServerJoinTicket(request: \(request), secret: ***)"
    }
}

/// Every address a server says it can be reached at, best first.
public struct ServerReach: Hashable, Sendable, Codable {
    public var url: String
    public var alternates: [String]
    public var pin: String?

    public init(url: String, alternates: [String] = [], pin: String? = nil) {
        self.url = url
        self.alternates = alternates
        self.pin = pin
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        url = try container.decode(String.self, forKey: .url)
        alternates = try container.decodeIfPresent([String].self, forKey: .alternates) ?? []
        pin = try container.decodeIfPresent(String.self, forKey: .pin)
    }
}

/// `GET /devices/requests/{id}`: what became of the question.
public struct ServerJoinProgress: Hashable, Sendable, Codable {

    public enum Status: String, Hashable, Sendable, Codable {
        case waiting
        case allowed
        case denied
        case expired
    }

    public var status: Status
    public var device: String?
    public var user: ServerUser?
    public var incarnation: String?
    public var reach: ServerReach?
    public var serverTimeMs: Int64

    public init(
        status: Status, device: String? = nil, user: ServerUser? = nil, incarnation: String? = nil, reach: ServerReach? = nil,
        serverTimeMs: Int64
    ) {
        self.status = status
        self.device = device
        self.user = user
        self.incarnation = incarnation
        self.reach = reach
        self.serverTimeMs = serverTimeMs
    }
}

/// A device that waits to be let in, as `GET /devices/requests` and the live channel's `requests` frame list it.
public struct ServerWaitingDevice: Hashable, Sendable, Codable, Identifiable {
    public var id: String
    public var name: String
    public var platform: String
    public var code: String
    public var createdAtMs: Int64
    public var expiresAtMs: Int64

    public init(id: String, name: String, platform: String, code: String, createdAtMs: Int64, expiresAtMs: Int64) {
        self.id = id
        self.name = name
        self.platform = platform
        self.code = code
        self.createdAtMs = createdAtMs
        self.expiresAtMs = expiresAtMs
    }

    /// The devices of a `requests` frame, or nil when the frame is another kind. An entry this version cannot read is left out.
    public static func waiting(in frame: PlayOnJSON) -> [ServerWaitingDevice]? {
        guard frame["t"].string == "requests", case .array(let entries) = frame["waiting"] else { return nil }
        return entries.compactMap { entry in
            guard let id = entry["id"].string, let name = entry["name"].string, let code = entry["code"].string else { return nil }
            return ServerWaitingDevice(
                id: id, name: name, platform: entry["platform"].string ?? "", code: code,
                createdAtMs: entry["createdAtMs"].int ?? 0, expiresAtMs: entry["expiresAtMs"].int ?? 0
            )
        }
    }
}

public struct ServerWaitingReply: Hashable, Sendable, Codable {
    public var requests: [ServerWaitingDevice]
}

/// A place on a server this device already holds: the token a person allowed, or one it kept from before its library was
/// erased. Everything `ServerSyncEngine.join` needs to sync without a code.
public struct ServerAdmission: Sendable, Equatable, CustomStringConvertible {
    public var baseURL: URL
    public var pin: String?
    public var serverName: String
    public var token: String
    public var device: String
    public var user: ServerUser
    public var incarnation: String
    public var serverTimeMs: Int64

    public init(
        baseURL: URL, pin: String?, serverName: String, token: String, device: String, user: ServerUser, incarnation: String,
        serverTimeMs: Int64
    ) {
        self.baseURL = baseURL
        self.pin = pin
        self.serverName = serverName
        self.token = token
        self.device = device
        self.user = user
        self.incarnation = incarnation
        self.serverTimeMs = serverTimeMs
    }

    public var description: String {
        "ServerAdmission(server: \(serverName), device: \(device), token: ***)"
    }
}
