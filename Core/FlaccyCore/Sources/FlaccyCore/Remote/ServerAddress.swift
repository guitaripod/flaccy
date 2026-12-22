import Foundation

/// Turns what a person types for a server into the base URL every Subsonic call hangs off.
///
/// A bare host gets `https://`, only `http` and `https` are accepted, and the
/// port and any path prefix are kept. A trailing `/`, a trailing `/rest` and any
/// query or fragment are dropped, because the client appends `/rest/<method>` itself.
///
/// Mirrored in Rust as `linux/shared/src/remote/server_address.rs`.
public enum ServerAddress {

    /// The normalized base URL, or nil when the input is empty, uses another scheme, or has no host.
    public static func normalize(_ input: String) -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard var components = URLComponents(string: candidate),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty
        else { return nil }
        components.scheme = scheme
        components.query = nil
        components.fragment = nil
        components.path = strippedPath(components.path)
        return components.url
    }

    /// Where else the server may answer when nothing at the typed address is one, in the order worth looking.
    ///
    /// An address copied from the browser leads to a page of the server, so the folders above it are tried. A server at
    /// home rarely has a certificate, so an address typed without a scheme is tried without encryption when it names a
    /// machine of the person's own, and one without a port on the ports Navidrome and Jellyfin listen on. A server out
    /// on the internet is never tried without encryption unless the person typed `http://`.
    public static func alternatives(to input: String) -> [URL] {
        guard let typed = normalize(input)?.absoluteString, let scheme = typed.components(separatedBy: "://").first else { return [] }
        let rest = typed.dropFirst(scheme.count + "://".count)
        let authority = String(rest.prefix { $0 != "/" })
        let paths = foldersAbove(String(rest.dropFirst(authority.count)))
        let (host, hasPort) = split(authority)
        let isOwn = LocalNetwork.place(of: host) != .anywhere
        let isBare = !input.contains("://")
        var found: [String] = []
        for scheme in isBare && isOwn ? ["http", scheme] : [scheme] {
            found += paths.map { "\(scheme)://\(authority)\($0)" }
        }
        if isOwn, !hasPort, isBare || scheme == "http" {
            found += usualPorts.map { "http://\(authority):\($0)" }
        }
        var seen: Set<String> = [typed]
        return found.filter { seen.insert($0).inserted }.compactMap(URL.init(string:))
    }

    /// Whether two addresses name the same place however they were typed: a host name ignores the case of its letters and
    /// the dot that may end it.
    public static func isSame(_ one: String, _ other: String) -> Bool {
        guard let one = normalize(one)?.absoluteString, let other = normalize(other)?.absoluteString else { return false }
        return withPlainHost(one) == withPlainHost(other)
    }

    /// The base URL with its host in small letters and without a dot at its end. A name and password before the host, and
    /// the path after it, stay as typed.
    private static func withPlainHost(_ base: String) -> String {
        guard let start = base.range(of: "://")?.upperBound else { return base }
        let authority = base[start...].prefix { $0 != "/" }
        let place = authority.lastIndex(of: "@").map { authority[authority.index(after: $0)...] } ?? authority
        let typed = split(String(place)).host
        var host = typed.lowercased()
        if host.count > 1, host.hasSuffix(".") { host.removeLast() }
        return base[..<place.startIndex] + host + base[place.startIndex...].dropFirst(typed.count)
    }

    /// Where Navidrome and Jellyfin listen unless told otherwise.
    private static let usualPorts = [4533, 8096]

    /// The path itself, then each folder above it, down to none.
    private static func foldersAbove(_ path: String) -> [String] {
        var paths = [path]
        while let last = paths.last, let slash = last.lastIndex(of: "/") {
            paths.append(String(last[..<slash]))
        }
        return paths
    }

    /// The host of `host:port` and whether a port follows it; the colons inside an IPv6 literal's brackets are its own.
    private static func split(_ authority: String) -> (host: String, hasPort: Bool) {
        let end = authority.lastIndex(of: "]") ?? authority.startIndex
        guard let colon = authority[end...].lastIndex(of: ":") else { return (authority, false) }
        return (String(authority[..<colon]), true)
    }

    /// Drops trailing slashes, then one trailing `/rest`, then any slashes that remain.
    private static func strippedPath(_ path: String) -> String {
        var result = trimmingTrailingSlashes(path)
        if result.hasSuffix("/rest") {
            result.removeLast("/rest".count)
        }
        return trimmingTrailingSlashes(result)
    }

    private static func trimmingTrailingSlashes(_ path: String) -> String {
        var result = path
        while result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }
}
