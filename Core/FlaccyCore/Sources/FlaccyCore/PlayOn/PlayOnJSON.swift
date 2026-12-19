import Foundation

/// A JSON value read the way `serde_json` reads it, so Play On's frames are understood alike on every client: a boolean is never
/// a number, an integer is told from a fraction, and anything missing reads as null.
public enum PlayOnJSON: Codable, Sendable, Equatable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([PlayOnJSON])
    case object([String: PlayOnJSON])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([PlayOnJSON].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: PlayOnJSON].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    /// Reads JSON text; `nil` when it is not JSON.
    public static func parse(_ data: Data) -> PlayOnJSON? {
        try? JSONDecoder().decode(PlayOnJSON.self, from: data)
    }

    /// The value as compact JSON with sorted keys and unescaped slashes.
    public var data: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data("null".utf8)
    }

    /// The value as compact JSON text.
    public var text: String {
        String(decoding: data, as: UTF8.self)
    }

    public subscript(key: String) -> PlayOnJSON {
        if case .object(let object) = self { return object[key] ?? .null }
        return .null
    }

    /// An integer, like `as_i64`: a fraction is not one.
    public var int: Int64? {
        if case .int(let value) = self { return value }
        return nil
    }

    /// A number of either kind, like `as_f64`.
    public var double: Double? {
        switch self {
        case .int(let value): Double(value)
        case .double(let value): value
        default: nil
        }
    }

    public var bool: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var string: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var array: [PlayOnJSON]? {
        if case .array(let value) = self { return value }
        return nil
    }

    public var object: [String: PlayOnJSON]? {
        if case .object(let value) = self { return value }
        return nil
    }

    public var isObject: Bool { object != nil }

    /// Equal as JSON: an integer equals a fraction of the same value, as both languages write `1.0` and `1` for the same level.
    public static func == (lhs: PlayOnJSON, rhs: PlayOnJSON) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null): true
        case (.bool(let a), .bool(let b)): a == b
        case (.string(let a), .string(let b)): a == b
        case (.array(let a), .array(let b)): a == b
        case (.object(let a), .object(let b)): a == b
        default:
            if let a = lhs.double, let b = rhs.double { a == b } else { false }
        }
    }
}
