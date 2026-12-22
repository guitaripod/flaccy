import FlaccyCore
import Foundation

/// The release group MusicBrainz matched for an album: the album across all
/// its pressings, so its year is the first release's, not a reissue's.
nonisolated struct MusicBrainzRelease: Sendable, Equatable {
    let id: String
    let releaseGroupID: String?
    let year: String?
    let genre: String?
    /// Every name the artists it is credited to go by, in every script.
    let artistNames: [String]
}

/// Picking an album's release group out of a MusicBrainz search, and telling
/// its genres from the rest of its free-text tags. Mirrors
/// `linux/library/src/album_lookup.rs`, which flaccy-server and the Linux
/// client share.
nonisolated enum MusicBrainzReleaseGroups {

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

    /// The release group of a search answer that is `wanted`: the one that
    /// agrees best, then the best scored, then the one with the most releases
    /// (the album rather than a stray single of the same name). Its year is
    /// its first release's, its genre the most-voted of its tags that is a
    /// genre, and its id the release whose cover is asked for after the
    /// group's.
    static func parse(_ json: [String: Any], wanted: CatalogMatch.Wanted) -> MusicBrainzRelease? {
        guard let groups = json["release-groups"] as? [[String: Any]] else { return nil }
        var best: (rank: (CatalogMatch.Agreement, Int, Int), group: [String: Any], releaseID: String, credits: [String])?
        for group in groups {
            let credits = MusicBrainzNames.credited(group["artist-credit"])
            guard let title = group["title"] as? String,
                  let agreement = wanted.agreement(title: title, credits: credits),
                  let releases = group["releases"] as? [[String: Any]],
                  let releaseID = releases.first?["id"] as? String
            else { continue }
            let rank = (agreement, group["score"] as? Int ?? 0, releases.count)
            if let current = best, !(rank > current.rank) { continue }
            best = (rank, group, releaseID, credits)
        }
        guard let best else { return nil }
        let date = best.group["first-release-date"] as? String ?? ""
        let year = date.count >= 4 && date.prefix(4).allSatisfy(\.isASCII) && date.prefix(4).allSatisfy(\.isNumber)
            ? String(date.prefix(4)) : nil
        return MusicBrainzRelease(
            id: best.releaseID,
            releaseGroupID: best.group["id"] as? String,
            year: year,
            genre: mostVotedGenre(best.group["tags"] as? [[String: Any]] ?? []),
            artistNames: best.credits
        )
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
}

/// The names MusicBrainz has for an artist, in every script and from every year.
nonisolated enum MusicBrainzNames {

    /// Every way an artist credit can be read: whole, as it is printed on the
    /// record, then each of its artists by every name they have.
    static func credited(_ credit: Any?) -> [String] {
        let parts = credit as? [[String: Any]] ?? []
        let printed = parts.map { ($0["name"] as? String ?? "") + ($0["joinphrase"] as? String ?? "") }.joined()
        let names = parts.flatMap { part in
            [part["name"] as? String].compactMap(\.self) + all(of: part["artist"] as? [String: Any] ?? [:])
        }
        return ([printed] + names).filter { !$0.isEmpty }
    }

    /// Every name of the first artist in a search answer who goes by `artist`,
    /// none when nobody there does.
    static func found(in answer: [String: Any], goingBy artist: String) -> [String] {
        (answer["artists"] as? [[String: Any]] ?? []).lazy.map(all)
            .first { $0.contains { CatalogMatch.isSameArtist($0, artist) } } ?? []
    }

    /// Every name of one artist: their own, the one they are sorted under, said
    /// in order, and each alias.
    private static func all(of artist: [String: Any]) -> [String] {
        let aliases = (artist["aliases"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        return [artist["name"] as? String, (artist["sort-name"] as? String).map(saidInOrder)].compactMap(\.self) + aliases
    }

    /// "Utada, Hikaru" as it is said.
    private static func saidInOrder(_ sortName: String) -> String {
        let halves = sortName.components(separatedBy: ", ")
        return halves.count == 2 ? "\(halves[1]) \(halves[0])" : sortName
    }
}
