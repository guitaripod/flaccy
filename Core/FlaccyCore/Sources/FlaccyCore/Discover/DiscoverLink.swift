import Foundation

/// The link that opens Discover, `flaccy://discover`, which App Store events point at.
public nonisolated enum DiscoverLink {

    public static func matches(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "flaccy" && url.host(percentEncoded: false)?.lowercased() == "discover"
    }
}
