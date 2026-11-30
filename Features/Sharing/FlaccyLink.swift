import Foundation

/// A flaccy.link page a client shares or opens: where the music's iTunes id is
/// and whether it names a song or an album. The page itself is served by
/// `services/flaccy-link`; `flaccy.midgarcorp.cc` is the address it wears until
/// flaccy.link is on the account, and every known host is accepted on the way in.
nonisolated struct FlaccyLink: Sendable, Hashable {

    enum Kind: String, Sendable {
        case song = "s"
        case album = "a"

        var noun: String {
            switch self {
            case .song: "song"
            case .album: "album"
            }
        }
    }

    let kind: Kind
    let id: String

    /// The page every client shares. flaccy.link is the name the app will wear
    /// once it is registered; the midgarcorp subdomain answers the same routes
    /// today, and both are accepted when a link comes back.
    static let host = "flaccy.midgarcorp.cc"
    private static let knownHosts: Set<String> = [
        host, "flaccy.link", "www.flaccy.link", "flaccy-link.midgarcorp.cc",
    ]

    init(kind: Kind, id: String) {
        self.kind = kind
        self.id = id
    }

    /// Reads a page URL or the app's own `flaccy://song/<id>` and
    /// `flaccy://album/<id>` links, so a recipient's tap lands in the app even
    /// from a client that can only hand over the custom scheme.
    init?(url: URL) {
        guard let host = url.host()?.lowercased() else { return nil }
        if url.scheme?.lowercased() == "flaccy" {
            let parts = Array(url.pathComponents.dropFirst())
            guard let kind = Self.kind(named: host), parts.count == 1,
                  let id = Self.validID(parts.first)
            else { return nil }
            self.init(kind: kind, id: id)
            return
        }
        let parts = Array(url.pathComponents.dropFirst())
        guard Self.knownHosts.contains(host), parts.count == 2,
              let kind = Self.kind(named: parts[0]), let id = Self.validID(parts[1])
        else { return nil }
        self.init(kind: kind, id: id)
    }

    /// The canonical page every client shares.
    var pageURL: URL {
        URL(string: "https://\(Self.host)/\(kind.rawValue)/\(id)")!
    }

    /// The same page addressed to the app directly, for a client that already
    /// has Flaccy installed.
    var appURL: URL {
        URL(string: "flaccy://\(kind.noun)/\(id)")!
    }

    /// The worker's JSON shape of the page, which is what the Apple clients read.
    var apiURL: URL {
        URL(string: "https://\(Self.host)/api/\(kind.rawValue)/\(id)")!
    }

    var displayText: String {
        "\(Self.host)/\(kind.rawValue)/\(id)"
    }

    private static func validID(_ raw: String?) -> String? {
        guard let raw, raw.count <= 15, raw.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return raw
    }

    private static func kind(named noun: String) -> Kind? {
        switch noun {
        case "s", "song": .song
        case "a", "album": .album
        default: nil
        }
    }
}
