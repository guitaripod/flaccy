import Foundation

/// Grokipedia, the encyclopedia an artist's story opens first, with Wikipedia beside it as the fallback.
public enum Grokipedia {

    /// The page Grokipedia files an English Wikipedia title under: "Guns N' Roses" at `/page/Guns_N'_Roses`.
    /// A slash and a plus are escaped, so "AC/DC" stays one path segment and a plus is never read as a space.
    public static func pageURL(title: String) -> URL? {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/+")
        guard let segment = trimmed.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: allowed) else {
            return nil
        }
        return URL(string: "https://grokipedia.com/page/\(segment)")
    }
}
