import Foundation

/// Grokipedia, the encyclopedia every story is read on. Wikipedia is offered only where Grokipedia has no page.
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

    /// The addresses Grokipedia may have an English Wikipedia title under, the likeliest first: the title as it is, or in
    /// small letters with its hyphens as underscores, where it keeps most titles with a colon ("Dune: Part Two" at
    /// `/page/dune:_part_two`).
    public static func pageURLs(title: String) -> [URL] {
        let small = pageURL(title: title.lowercased().replacingOccurrences(of: "-", with: "_"))
        return [pageURL(title: title), small].compactMap(\.self).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}
