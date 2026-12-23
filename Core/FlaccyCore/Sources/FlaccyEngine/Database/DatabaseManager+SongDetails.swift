import FlaccyCore
import Foundation
import GRDB

/// A song of the library folder whose tags have not been asked for a year and a genre.
public struct UnaskedSong: Sendable, Equatable {
    public let path: String
    /// Whether all that is known of it comes from its name and its folders, because its file did not answer the scan in time or
    /// once stopped the app. Such a song has no length.
    public let isFiledByName: Bool
}

/// The year and the genres each song's own file states, kept in its row. An album shows them wherever neither the person nor a
/// lookup has named its own (`albumInfo`). Both columns are NULL until the file has been asked and empty when it names none.
/// Mirrors `linux/library/src/db/song_details.rs`.
extension DatabaseManager {

    /// The songs that are still to be asked, by path.
    public func songsWithoutDetails() throws -> [UnaskedSong] {
        try dbQueue.read { db in
            try Row.fetchAll(
                db,
                sql: "SELECT fileURL, duration = 0 AS isFiledByName FROM tracks WHERE taggedGenre IS NULL AND remoteServer IS NULL ORDER BY fileURL"
            ).map { UnaskedSong(path: $0["fileURL"], isFiledByName: $0["isFiledByName"]) }
        }
    }

    /// Whether a song of the library folder is still to be asked. Until then nobody else is asked about its album.
    public func hasUnaskedSongs() throws -> Bool {
        try dbQueue.read { db in
            try Bool.fetchOne(
                db, sql: "SELECT EXISTS(SELECT 1 FROM tracks WHERE taggedGenre IS NULL AND remoteServer IS NULL)"
            ) ?? false
        }
    }

    /// Has the songs at `paths` asked again, whose files are others now.
    public func forgetSongDetails(of paths: some Sequence<String>) throws {
        try dbQueue.write { db in
            let update = try db.makeStatement(sql: "UPDATE tracks SET taggedYear = NULL, taggedGenre = NULL WHERE fileURL = ?")
            for path in paths { try update.execute(arguments: [path]) }
        }
    }

    /// Keeps what the files of songs already in the library state, by path.
    public func keepSongDetails(_ songs: [String: SongDetails]) throws {
        guard !songs.isEmpty else { return }
        try dbQueue.write { db in
            let update = try db.makeStatement(
                sql: "UPDATE tracks SET taggedYear = ?, taggedGenre = ? WHERE fileURL = ? AND taggedGenre IS NULL"
            )
            for (path, details) in songs {
                try update.execute(arguments: [details.year ?? "", details.genre ?? "", path])
            }
        }
    }

    /// The year and the genres the songs of a release state, `title` being its name on the album page or in a song's tag and
    /// `artist` its credit or one of its performers.
    static func songDetails(ofRelease title: String, artist: String, in db: Database) throws -> SongDetails {
        guard !title.isEmpty else { return SongDetails() }
        let songs = try Row.fetchAll(
            db,
            sql: """
                SELECT albumTitle, artist, COALESCE(NULLIF(albumArtist, ''), artist) AS credit, taggedYear, taggedGenre
                FROM tracks WHERE albumTitle BETWEEN ?1 AND ?1 || char(1114111) ORDER BY id
                """,
            arguments: [title]
        ).filter { song in
            let album: String = song["albumTitle"]
            return album == title || LibraryHygiene.releaseTitle(album) == title
        }
        let wanted = LibraryHygiene.artistKey(artist)
        let credits = Set(songs.compactMap { song -> String? in
            let credit: String = song["credit"]
            return [song["artist"], credit].contains { LibraryHygiene.artistKey($0) == wanted } ? credit : nil
        })
        let release = songs.filter { credits.contains($0["credit"]) }
        return SongDetails(
            year: SongDetails.albumYear(of: release.compactMap { $0["taggedYear"] }),
            genre: SongDetails.albumGenre(of: release.compactMap { $0["taggedGenre"] })
        )
    }

    /// The songs of the library folder that make up one release while its files are read again: `?1` is their album title, `?2` and
    /// `?3` the credits the song just read had and has, `?4` its folder with the closing slash. The folder counts because new tags
    /// can take a song's credit away until the whole library is on the table again (`resolveAlbumCredits`).
    private static let releaseSQL = """
        FROM tracks WHERE albumTitle = ?1 AND remoteServer IS NULL AND (
            COALESCE(NULLIF(albumArtist, ''), artist) IN (?2, ?3)
            OR rtrim(fileURL, replace(fileURL, '/', '')) = ?4)
        """

    /// Lets go of the year or the genres the album of the song at `path` was given by a lookup or by hand once most of its songs
    /// state others and this one did not before: whoever changed the tags has said what the album is. `credit` is what the song was
    /// filed under and `before` what it stated until now, nil for one never asked.
    static func followNewTags(
        path: String, credit: String, before: SongDetails?, now: SongDetails, in db: Database
    ) throws {
        guard let before else { return }
        let details: [(known: String, tagged: String, before: String?, now: String?, saysTheSame: (String, String) -> Bool)] = [
            ("year", "taggedYear", before.year, now.year, { $0 == $1 }),
            ("genre", "taggedGenre", before.genre, now.genre, namesTheSameGenres),
        ]
        for detail in details {
            guard let now = detail.now, now != detail.before, let song = try Row.fetchOne(
                db,
                sql: "SELECT albumTitle, COALESCE(NULLIF(albumArtist, ''), artist) AS credit FROM tracks WHERE fileURL = ?",
                arguments: [path]
            ) else { continue }
            let title: String = song["albumTitle"]
            let newCredit: String = song["credit"]
            let folder = AlbumCredit.releaseScope(relativePath: path).map { $0 + "/" }
            let isShared = try Bool.fetchOne(
                db, sql: "SELECT 2 * TOTAL(\(detail.tagged) IS ?5) > COUNT(*) \(releaseSQL)",
                arguments: [title, credit, newCredit, folder, now]
            ) ?? false
            guard isShared else { continue }
            let given = try Row.fetchAll(
                db,
                sql: """
                    SELECT id, \(detail.known) AS given FROM albumInfo
                    WHERE \(detail.known) IS NOT NULL AND title IN (?1, ?5) AND (artist = ?2
                        OR artist IN (SELECT artist \(releaseSQL))
                        OR artist IN (SELECT COALESCE(NULLIF(albumArtist, ''), artist) \(releaseSQL)))
                    """,
                arguments: [title, credit, newCredit, folder, LibraryHygiene.releaseTitle(title)]
            )
            for row in given where !detail.saysTheSame(row["given"], now) {
                try db.execute(sql: "UPDATE albumInfo SET \(detail.known) = NULL WHERE id = ?", arguments: [row["id"] as Int64])
            }
        }
    }

    private static func namesTheSameGenres(_ a: String, _ b: String) -> Bool {
        let keys = { (text: String) in Set(Genres.names(in: text, artists: []).map(Genres.key)) }
        return keys(a) == keys(b)
    }
}
