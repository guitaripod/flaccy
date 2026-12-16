import Foundation

/// The Wikipedia to read an artist's story from: its subdomain, and the script
/// variant Chinese articles are converted to.
public struct WikipediaWiki: Sendable, Equatable {
    public var language: String
    public var variant: String?

    public init(language: String, variant: String?) {
        self.language = language
        self.variant = variant
    }

    /// The Wikipedia for an app localization such as `de`, `pt-BR` or
    /// `zh-Hant`.
    public static func forLocalization(_ localization: String) -> WikipediaWiki {
        let lower = LyricsText.trim(localization).lowercased().replacingOccurrences(of: "_", with: "-")
        let variant: String?
        switch lower {
        case "zh-hans", "zh-cn", "zh-sg": variant = "zh-cn"
        case "zh-hant", "zh-tw", "zh-hk", "zh-mo": variant = "zh-tw"
        default: variant = nil
        }
        let language = lower.split(separator: "-", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let valid = !language.isEmpty && language.unicodeScalars.allSatisfy { ("a"..."z").contains($0) }
        return WikipediaWiki(language: valid ? language : "en", variant: variant)
    }
}
