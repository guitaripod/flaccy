import FlaccyCore
import Foundation

/// The release group MusicBrainz matched for an album: the album across all
/// its pressings, so its year is the first release's, not a reissue's.
nonisolated struct MusicBrainzRelease: Sendable, Equatable {
    let id: String
    let releaseGroupID: String?
    let year: String?
    let genre: String?
}

/// Picking an album's release group out of a MusicBrainz search, and telling
/// its genres from the rest of its free-text tags. Mirrors
/// `linux/library/src/album_lookup.rs`, which flaccy-server and the Linux
/// client share.
nonisolated enum MusicBrainzReleaseGroups {

    /// How many release groups a search weighs before giving up on a match.
    static let searchLimit = 5

    /// MusicBrainz's list of genres (`/ws/2/genre/all?fmt=txt`), bundled from
    /// `linux/data/musicbrainz-genres.txt`. Its tags are free text ("1979",
    /// "title on cover", an artist's name); only those on this list are
    /// genres, the rule MusicBrainz's own `inc=genres` applies.
    static let genres: Set<String> = {
        guard let url = Bundle.main.url(forResource: "musicbrainz-genres", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return [] }
        return Set(
            text.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        )
    }()

    /// The search for `album` by `artist`, each grouped under its own field.
    static func query(artist: String, album: String) -> String {
        "releasegroup:(\(luceneEscaped(album))) AND artist:(\(luceneEscaped(artist)))"
    }

    /// `text` with Lucene's operators escaped, so a title such as "Star Wars:
    /// The Old Republic" or "M.I.A.M.I." is searched as words, not as a field
    /// name or a wildcard.
    static func luceneEscaped(_ text: String) -> String {
        var escaped = ""
        for character in text {
            if #"+-&|!(){}[]^"~*?:\/"#.contains(character) {
                escaped.append("\\")
            }
            escaped.append(character)
        }
        return escaped
    }

    /// The release group of a search answer that is `album`: the one whose
    /// title agrees best, then the best scored, then the one with the most
    /// releases (the album rather than a stray single of the same name). Its
    /// year is its first release's, its genre the most-voted of its tags that
    /// is a genre, and its id the release whose cover is asked for after the
    /// group's.
    static func parse(_ json: [String: Any], album: String) -> MusicBrainzRelease? {
        guard let groups = json["release-groups"] as? [[String: Any]] else { return nil }
        var best: (rank: (Int, Int, Int), group: [String: Any], releaseID: String)?
        for group in groups {
            guard let title = group["title"] as? String,
                  let agreement = titleAgreement(album: album, candidate: title),
                  let releases = group["releases"] as? [[String: Any]],
                  let releaseID = releases.first?["id"] as? String
            else { continue }
            let rank = (agreement, group["score"] as? Int ?? 0, releases.count)
            if let current = best, !(rank > current.rank) { continue }
            best = (rank, group, releaseID)
        }
        guard let best else { return nil }
        let date = best.group["first-release-date"] as? String ?? ""
        let year = date.count >= 4 && date.prefix(4).allSatisfy(\.isASCII) && date.prefix(4).allSatisfy(\.isNumber)
            ? String(date.prefix(4)) : nil
        return MusicBrainzRelease(
            id: best.releaseID,
            releaseGroupID: best.group["id"] as? String,
            year: year,
            genre: mostVotedGenre(best.group["tags"] as? [[String: Any]] ?? [])
        )
    }

    /// How well a release group's title agrees with the album's: 2 when they
    /// match once edition decoration is removed ("Hybrid Theory (20th
    /// Anniversary Edition)"), 1 when they match once every bracket is removed
    /// ("Sexy People (The Fiat Song)"), nil when they are different records
    /// ("The Interview" is not "The Interview Sessions").
    static func titleAgreement(album: String, candidate: String) -> Int? {
        let cleaned = comparable(LyricsQuery.cleanTitle(album))
        if !cleaned.isEmpty, cleaned == comparable(LyricsQuery.cleanTitle(candidate)) {
            return 2
        }
        let bare = comparable(withoutBrackets(album))
        return !bare.isEmpty && bare == comparable(withoutBrackets(candidate)) ? 1 : nil
    }

    private static func mostVotedGenre(_ tags: [[String: Any]]) -> String? {
        var kept: (name: String, count: Int)?
        for tag in tags {
            guard let name = tag["name"] as? String, let count = tag["count"] as? Int,
                  count > 0, genres.contains(name)
            else { continue }
            if let current = kept, current.count >= count { continue }
            kept = (name, count)
        }
        return kept?.name
    }

    /// Letters and digits alone, lowercased, without a trailing "EP" or
    /// "Single", so punctuation, apostrophes and spacing never decide a match.
    private static func comparable(_ title: String) -> String {
        var words = title.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
        if words.count > 1, let last = words.last, last == "ep" || last == "single" {
            words.removeLast()
        }
        return words.joined()
    }

    private static func withoutBrackets(_ title: String) -> String {
        var depth = 0
        var kept = ""
        for character in title {
            switch character {
            case "(", "[", "{": depth += 1
            case ")", "]", "}": depth = max(0, depth - 1)
            default: if depth == 0 { kept.append(character) }
            }
        }
        return kept
    }
}
