import Foundation

/// The names a person reads for the artists behind their music.
///
/// `LibraryHygiene.artistKey` decides which credits belong together, so it cuts at every word that can join two artists,
/// and plays, song volumes and server ids are built from it, so it never changes. Shown to a person that cut is wrong: it
/// reads "Simon" for Simon & Garfunkel and "Earth, Wind" for Earth, Wind & Fire. The names here leave out guests and
/// otherwise say what the record says.
///
/// Mirrored in Rust as `linux/library/src/artist_names.rs`; both halves are pinned by the same cases.
public enum ArtistNames {

    /// The act a credit names, its guests left out: "Pitbull feat. Ne-Yo" is "Pitbull", while "Simon & Garfunkel",
    /// "Florence + The Machine" and "Melleefresh vs deadmau5" stay whole.
    public static func act(_ credit: String) -> String {
        acts(credit)
    }

    private static let acts = SpellingAnswers(CreditLead(cutAt: [
        ";", " feat. ", " feat ", " ft. ", " ft ", " featuring ", " (feat.", " (ft.", " (featuring",
    ]).cut)

    /// The key credits share when the library lists them as one artist: the lead of the act. Leaving the guests out first
    /// keeps "Lil Nas X feat. Cardi B" with "Lil Nas X" instead of cutting it at the "X", and an act written in symbols
    /// alone ("!!!") keeps a key of its own instead of sharing the empty one with every other.
    public static func key(_ credit: String) -> String {
        keys(credit)
    }

    private static let keys = SpellingAnswers { credit in
        let act = act(credit)
        let key = LibraryHygiene.artistKey(act)
        return key.isEmpty ? "\u{1}" + act.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : key
    }

    /// The artist an album is shown under, from its songs' release credits and performers.
    ///
    /// The most frequent credit is shown whole when it is the act most of the songs are by, or when no song is by it, which
    /// means somebody wrote it on the release. A joint credit that only some of the songs carry, as on an untagged album
    /// with a different partner on every song, says too much for the whole record and gives way to its lead.
    public static func album(credits: [String], performers: [String]) -> String {
        let shown = AlbumCredit.majority(of: credits.map(act))
        let lead = LibraryHygiene.primaryArtist(shown)
        guard lead != shown else { return shown }
        let whole = LibraryHygiene.normalize(shown)
        let carrying = performers.count { starts(LibraryHygiene.normalize(act($0)), with: whole) }
        return carrying == 0 || carrying * 2 > performers.count ? shown : lead
    }

    /// Whether `text` begins with `prefix`, byte for byte, so both clients answer alike for scripts whose marks combine.
    static func starts(_ text: String, with prefix: String) -> Bool {
        text.utf8.starts(with: prefix.utf8)
    }
}

/// The artists a library lists, and the one name each is shown under.
///
/// Every credit that shares an `ArtistNames.key` is one artist. The name is the act the others only add to, in its most
/// frequent spelling: "Kanye West" beside "Kanye West & Malik Yusef", "Simon & Garfunkel" when nothing shorter is there.
/// When the credits pair one artist with several others, none of them names the artist and the shared lead does: "Nick
/// Cave" for The Bad Seeds and Warren Ellis together.
public struct ArtistRoster: Sendable, Equatable {

    private let names: [String: String]

    public init(credits: some Sequence<String>) {
        var counts: [String: Int] = [:]
        for credit in credits { counts[credit, default: 0] += 1 }
        var acts: [String: [String: Int]] = [:]
        for (credit, count) in counts {
            acts[ArtistNames.key(credit), default: [:]][ArtistNames.act(credit), default: 0] += count
        }
        names = acts.mapValues(Self.name(of:))
    }

    /// The name the library shows the artist of `credit` under, or the act itself for an artist it does not hold.
    public func name(for credit: String) -> String {
        listedName(for: credit) ?? ArtistNames.act(credit)
    }

    /// The name the library shows the artist of `credit` under, or nil for an artist it does not hold.
    public func listedName(for credit: String) -> String? {
        names[ArtistNames.key(credit)]
    }

    private static func name(of acts: [String: Int]) -> String {
        var spellings: [String: [String: Int]] = [:]
        for (act, count) in acts { spellings[LibraryHygiene.normalize(act), default: [:]][act] = count }
        let shared = spellings.first { candidate in
            spellings.keys.allSatisfy { ArtistNames.starts($0, with: candidate.key) }
        }
        if let shared { return AlbumCredit.majority(of: shared.value) }
        var leads: [String: Int] = [:]
        for (act, count) in acts { leads[LibraryHygiene.primaryArtist(act), default: 0] += count }
        return AlbumCredit.majority(of: leads)
    }
}
