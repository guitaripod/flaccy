import Foundation

/// The folders of the library a scan could not look into, each with the system's reason: one it has no permission for, or
/// any on a network drive whose connection broke while it was being read. What the library knows of them stays, since
/// nobody has seen that it is gone. Mirrored in Rust as `linux/shared/src/unread_folders.rs`.
public struct UnreadFolders: Sendable, Equatable {

    /// The cause of each folder by its path in the library, empty for the library's own folder.
    private var causes: [String: String] = [:]

    public init() {}

    public var isEmpty: Bool { causes.isEmpty }

    public mutating func note(_ folder: String, cause: String) {
        causes[folder] = cause
    }

    /// Whether the song at `path` is in one of them, however deep.
    public func hold(_ path: String) -> Bool {
        guard !causes.isEmpty else { return false }
        if causes[""] != nil { return true }
        let bytes = path.utf8
        return bytes.indices.contains { bytes[$0] == UInt8(ascii: "/") && causes[String(path[..<$0])] != nil }
    }

    /// What the log says about them and about the `kept` songs the library has in them, or nil when every folder was read.
    public func summary(kept: Int) -> String? {
        guard let folder = causes.keys.min(), let cause = causes[folder] else { return nil }
        let named = folder.isEmpty ? "the music folder" : folder
        let others = switch causes.count - 1 {
        case 0: ""
        case 1: " and another folder"
        case let count: " and \(count) other folders"
        }
        let them = causes.count == 1 ? "it" : "them"
        let staying = switch kept {
        case 0: ""
        case 1: " The song the library has in \(them) stays."
        default: " The \(kept) songs the library has in \(them) stay."
        }
        return "Couldn't read \(named)\(others): \(cause).\(staying)"
    }
}
