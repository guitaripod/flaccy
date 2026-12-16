import Foundation

/// One `== Heading ==` part of an article's plain text.
public struct MeaningSection: Sendable, Equatable {
    public var heading: String
    public var level: Int
    public var body: [String]
}

public struct SongStorySection: Sendable, Equatable, Codable {
    public var heading: String
    public var body: String

    public init(heading: String, body: String) {
        self.heading = heading
        self.body = body
    }
}

/// What Grokipedia says about a song: the introduction and the sections about
/// its meaning and making, cut to size, with where they came from.
public struct SongStory: Sendable, Equatable, Codable {
    public var article: String
    public var url: String
    public var language: String
    public var lead: String
    public var sections: [SongStorySection]

    public init(article: String, url: String, language: String, lead: String, sections: [SongStorySection]) {
        self.article = article
        self.url = url
        self.language = language
        self.lead = lead
        self.sections = sections
    }
}

/// Finding a song's own Grokipedia article and the parts of it about what the
/// song means. Mirrored in Rust as `linux/shared/src/meaning/grokipedia.rs`.
public enum MeaningGrokipedia {

    /// How many search results are weighed before giving up on an article.
    public static let searchLimit = 50
    /// UTF-16 units kept of the article's introduction, of each section, and
    /// of everything handed to the model as background.
    public static let leadLimit = 1_500
    public static let sectionLimit = 2_000
    public static let backgroundLimit = 3_000
    /// The most sections of an article shown beside its introduction.
    public static let mostSections = 3

    /// Words in a section heading that promise the song's meaning or making.
    private static let meaningWords: Set<String> = [
        "background", "composition", "concept", "content", "inspiration", "inspirations",
        "interpretation", "interpretations", "lyric", "lyrical", "lyrics", "meaning", "meanings",
        "message", "origin", "origins", "song", "story", "subject", "theme", "themes", "writing",
        "written", "narrative",
    ]

    /// Words that mark a heading as about the record's life after it was
    /// made, which win over a meaning word in the same heading.
    private static let offTopicWords: Set<String> = [
        "accolades", "awards", "bibliography", "certification", "certifications", "chart", "charts",
        "controversy", "cover", "covers", "credits", "critical", "culture", "format", "formats",
        "legacy", "links", "listing", "live", "notes", "parodies", "performances", "personnel",
        "reception", "references", "release", "remixes", "sales", "versions", "video",
    ]

    private static let nonSongQualifiers: Set<String> = [
        "album", "book", "episode", "ep", "film", "game", "novel", "series", "soundtrack",
    ]

    private static let songWords: Set<String> = [
        "anthem", "ballad", "composition", "recording", "single", "song", "songs", "track", "tune",
    ]

    private static let titleDashes = [" - ", " \u{2013} ", " \u{2014} "]

    /// The song a recording is a version of, for finding writing about it: a
    /// leading track number removed, then the lyrics query's cleaning, then
    /// every bracketed group and a dashed suffix ("- Live", "- Radio Edit").
    /// A live take or a remix means what the song means.
    public static func songTitle(_ title: String) -> String {
        let cleaned = LyricsQuery.cleanTitle(stripTrackNumber(LyricsText.trim(title)))
        let ungrouped = removeGroups(cleaned)
        let undashed = titleDashes
            .compactMap { ungrouped.range(of: $0)?.lowerBound }
            .min()
            .map { String(ungrouped[..<$0]) } ?? ungrouped
        let collapsed = undashed
            .unicodeScalars
            .split(omittingEmptySubsequences: true, whereSeparator: LyricsText.isWhitespace)
            .map { LyricsText.string($0) }
            .joined(separator: " ")
        return collapsed.isEmpty ? cleaned : collapsed
    }

    /// What to search Grokipedia for.
    public static func searchTerms(title: String, artist: String) -> String {
        "\(songTitle(title)) \(LyricsQuery.leadArtist(artist)) song"
    }

    /// Whether an article title is the song's own: its title less a trailing
    /// disambiguation reads as the song's title, and a qualifier that names
    /// another work type is refused.
    public static func titleMatches(article: String, title: String) -> Bool {
        let (base, qualifier) = splitDisambiguation(article)
        guard tokens(base) == tokens(songTitle(title)) else { return false }
        let qualifierWords = tokens(qualifier)
        let aboutSong = qualifierWords.contains { $0 == "song" || $0 == "single" }
        let offTopic = qualifierWords.contains(where: nonSongQualifiers.contains)
        return !offTopic || aboutSong
    }

    /// Whether a parsed article is about a song by `artist`.
    public static func confirmsSong(_ story: SongStory, artist: String) -> Bool {
        let lead = tokens(story.lead)
        let wanted = tokens(LyricsQuery.leadArtist(artist))
        guard !wanted.isEmpty else { return false }
        return containsRun(lead, wanted) && lead.contains(where: songWords.contains)
    }

    /// The article's markdown as the `== Heading ==` plain text the story
    /// parser reads: links become their words, citations vanish, and the page
    /// title is left out.
    public static func plainFromMarkdown(_ markdown: String) -> String {
        var out = ""
        var paragraph = ""
        for raw in LyricsText.lines(markdown) {
            let line = LyricsText.trim(raw)
            if line.isEmpty {
                flushParagraph(&out, &paragraph)
                continue
            }
            if let (level, heading) = markdownHeading(line) {
                flushParagraph(&out, &paragraph)
                if level == 1 { continue }
                let heading = cleanInline(heading)
                if heading.isEmpty { continue }
                if level == 2 {
                    out += "== \(heading) ==\n"
                } else {
                    out += heading + "\n"
                }
                continue
            }
            if line.hasPrefix("|"), line.hasSuffix("|") {
                flushParagraph(&out, &paragraph)
                if let row = tableRow(line) { out += row + "\n" }
                continue
            }
            if let item = listItem(line) {
                flushParagraph(&out, &paragraph)
                let item = cleanInline(item)
                if !item.isEmpty { out += item + "\n" }
                continue
            }
            let cleaned = cleanInline(line)
            if cleaned.isEmpty { continue }
            if !paragraph.isEmpty { paragraph += " " }
            paragraph += cleaned
        }
        flushParagraph(&out, &paragraph)
        return out
    }

    private static func flushParagraph(_ out: inout String, _ paragraph: inout String) {
        guard !paragraph.isEmpty else { return }
        out += paragraph + "\n"
        paragraph = ""
    }

    private static func markdownHeading(_ line: String) -> (Int, String)? {
        let scalars = Array(line.unicodeScalars)
        let level = scalars.prefix(while: { $0 == "#" }).count
        guard level > 0, scalars.count > level + 1, scalars[level] == " " else { return nil }
        var heading = LyricsText.trim(LyricsText.string(scalars[(level + 1)...]))
        while heading.hasSuffix("#") { heading.removeLast() }
        heading = LyricsText.trim(heading)
        return heading.isEmpty ? nil : (level, heading)
    }

    private static func tableRow(_ line: String) -> String? {
        if line.unicodeScalars.allSatisfy({ $0 == "|" || $0 == "-" || $0 == ":" || LyricsText.isWhitespace($0) }) {
            return nil
        }
        let cells = line
            .trimmingCharacters(in: CharacterSet(charactersIn: "|"))
            .components(separatedBy: "|")
            .map { cleanInline(LyricsText.trim($0)) }
            .filter { !$0.isEmpty }
        return cells.isEmpty ? nil : cells.joined(separator: " · ")
    }

    private static func listItem(_ line: String) -> String? {
        for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count))
        }
        let digits = line.unicodeScalars.prefix(while: { ("0"..."9").contains($0) }).count
        guard digits > 0 else { return nil }
        let rest = String(line.unicodeScalars.dropFirst(digits))
        for marker in [". ", ") "] where rest.hasPrefix(marker) {
            return String(rest.dropFirst(marker.count))
        }
        return nil
    }

    private static func cleanInline(_ text: String) -> String {
        let characters = Array(text)
        var out = ""
        var index = 0
        while index < characters.count {
            if characters[index] == "!", index + 1 < characters.count, characters[index + 1] == "[",
               let (_, end) = linkAt(characters, open: index + 1) {
                index = end
                continue
            }
            if characters[index] == "[", let (label, end) = linkAt(characters, open: index) {
                out += cleanInline(label)
                index = end
                continue
            }
            let character = characters[index]
            if character != "*" && character != "`" { out.append(character) }
            index += 1
        }
        return out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func linkAt(_ characters: [Character], open: Int) -> (String, Int)? {
        var close = open + 1
        while close < characters.count && characters[close] != "]" { close += 1 }
        guard close < characters.count, close + 1 < characters.count, characters[close + 1] == "(" else {
            return nil
        }
        var depth = 1
        var end = close + 2
        while end < characters.count {
            if characters[end] == "(" {
                depth += 1
            } else if characters[end] == ")" {
                depth -= 1
                if depth == 0 {
                    return (String(characters[(open + 1)..<close]), end + 1)
                }
            }
            end += 1
        }
        return nil
    }

    /// Splits the plain text the client builds from an article's markdown
    /// into its introduction and its sections, each a list of paragraphs.
    public static func parseExtract(_ extract: String) -> (lead: [String], sections: [MeaningSection]) {
        var lead: [String] = []
        var sections: [MeaningSection] = []
        for raw in LyricsText.lines(extract) {
            let line = LyricsText.trim(raw)
            guard !line.isEmpty else { continue }
            if let (level, heading) = heading(of: line) {
                sections.append(MeaningSection(heading: heading, level: level, body: []))
                continue
            }
            if sections.isEmpty {
                lead.append(line)
            } else {
                sections[sections.count - 1].body.append(line)
            }
        }
        return (lead, sections)
    }

    /// Whether a section heading promises what the song means or how it was
    /// made.
    public static func isMeaningHeading(_ heading: String) -> Bool {
        let words = tokens(heading)
        return words.contains(where: meaningWords.contains) && !words.contains(where: offTopicWords.contains)
    }

    /// The story an article tells: its introduction, and with `withSections`
    /// (an English article, whose headings can be read) up to `mostSections`
    /// sections about the song's meaning, each cut to size. `nil` when
    /// nothing is left.
    public static func story(
        article: String, url: String, language: String, extract: String, withSections: Bool
    ) -> SongStory? {
        let parsed = parseExtract(extract)
        let lead = MeaningText.clip(parsed.lead, limit: leadLimit)
        let sections: [SongStorySection] = withSections
            ? parsed.sections
                .filter { !$0.body.isEmpty && isMeaningHeading($0.heading) }
                .prefix(mostSections)
                .map { SongStorySection(heading: $0.heading, body: MeaningText.clip($0.body, limit: sectionLimit)) }
                .filter { !$0.body.isEmpty }
            : []
        guard !lead.isEmpty || !sections.isEmpty else { return nil }
        return SongStory(article: article, url: url, language: language, lead: lead, sections: sections)
    }

    /// The story as one passage for the model, sections introduced by their
    /// headings, cut to `backgroundLimit`.
    public static func background(_ story: SongStory) -> String {
        var paragraphs = story.lead.components(separatedBy: "\n\n")
        for section in story.sections {
            let parts = section.body.components(separatedBy: "\n\n")
            if let first = parts.first {
                paragraphs.append("\(section.heading): \(first)")
            }
            paragraphs.append(contentsOf: parts.dropFirst())
        }
        return MeaningText.clip(paragraphs, limit: backgroundLimit)
    }

    /// `== Heading ==` at any depth, as its depth and text.
    private static func heading(of line: String) -> (Int, String)? {
        let scalars = Array(line.unicodeScalars)
        let level = scalars.prefix(while: { $0 == "=" }).count
        guard level >= 2, scalars.count > level * 2,
              scalars.suffix(level).allSatisfy({ $0 == "=" })
        else { return nil }
        let inner = LyricsText.trim(LyricsText.string(scalars[level..<(scalars.count - level)]))
        guard !inner.isEmpty else { return nil }
        return (level, inner)
    }

    /// Lowercased runs of letters and digits, the way titles and descriptions
    /// are compared.
    private static func tokens(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private static func containsRun(_ haystack: [String], _ needle: [String]) -> Bool {
        guard !needle.isEmpty, haystack.count >= needle.count else { return false }
        return (0...(haystack.count - needle.count)).contains { start in
            Array(haystack[start..<(start + needle.count)]) == needle
        }
    }

    /// "Kim (song)" as "Kim" and "song"; a title without a trailing group as
    /// itself and nothing.
    private static func splitDisambiguation(_ title: String) -> (String, String) {
        let trimmed = LyricsText.trim(title)
        guard trimmed.hasSuffix(")"), let open = trimmed.range(of: " (", options: .backwards) else {
            return (trimmed, "")
        }
        let base = String(trimmed[..<open.lowerBound])
        let qualifier = String(trimmed[open.upperBound...].dropLast())
        return (base, qualifier)
    }

    /// "09 - Song" and "9. Song" as "Song"; a number that is the title's own
    /// first word ("99 Problems") stays.
    private static func stripTrackNumber(_ title: String) -> String {
        let scalars = Array(title.unicodeScalars)
        let digits = scalars.prefix(while: { ("0"..."9").contains($0) }).count
        guard digits > 0, digits <= 3 else { return title }
        let rest = LyricsText.trimStart(Array(scalars[digits...]))
        guard let mark = rest.first, mark == "-" || mark == "." else { return title }
        let after = Array(rest.dropFirst())
        guard let space = after.first, LyricsText.isWhitespace(space) else { return title }
        let remainder = LyricsText.string(LyricsText.trimStart(after))
        return remainder.isEmpty ? title : remainder
    }

    /// The text with every top-level `(…)` or `[…]` group removed; a group
    /// that never closes is kept as written.
    private static func removeGroups(_ text: String) -> String {
        let scalars = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView()
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar == "(" || scalar == "[", let close = matchingClose(scalars, open: index) {
                index = close + 1
                continue
            }
            out.append(scalar)
            index += 1
        }
        return String(out)
    }

    private static func matchingClose(_ scalars: [Unicode.Scalar], open: Int) -> Int? {
        var depth = 0
        for index in open..<scalars.count {
            switch scalars[index] {
            case "(", "[":
                depth += 1
            case ")", "]":
                depth -= 1
                if depth == 0 { return index }
            default:
                break
            }
        }
        return nil
    }
}
