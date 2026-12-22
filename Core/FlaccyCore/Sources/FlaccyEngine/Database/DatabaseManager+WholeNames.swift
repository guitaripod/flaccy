import FlaccyCore
import GRDB

extension DatabaseManager {

    /// Fills the row of a title under one artist from its row under another. What the first row already says stays.
    private static let handOverSQL = """
        INSERT INTO albumInfo (title, artist, coverArtURL, coverArtData, customCoverData, musicBrainzID, year, genre)
        SELECT title, :whole, coverArtURL, coverArtData, customCoverData, musicBrainzID, year, genre
        FROM albumInfo WHERE title = :title AND artist = :cut
        ON CONFLICT(title, artist) DO UPDATE SET
            coverArtURL = COALESCE(albumInfo.coverArtURL, excluded.coverArtURL),
            coverArtData = COALESCE(albumInfo.coverArtData, excluded.coverArtData),
            customCoverData = COALESCE(albumInfo.customCoverData, excluded.customCoverData),
            musicBrainzID = COALESCE(albumInfo.musicBrainzID, excluded.musicBrainzID),
            year = COALESCE(albumInfo.year, excluded.year),
            genre = COALESCE(albumInfo.genre, excluded.genre)
        """

    /// Gives a release by two artists the cover, year and genre an older version found for it. Until Flaccy 2.4.1 a name
    /// ended at the first word that can join two artists, so what was found for Lou Reed & Metallica was stored under Lou
    /// Reed. Nothing asks for it there any more, and the release stood bare until a lookup had answered again. Mirrored in
    /// Rust as `Db::hand_facts_to_whole_names`.
    static func handFactsToWholeNames(_ db: Database) throws {
        let filed = try Row.fetchAll(
            db, sql: "SELECT DISTINCT albumTitle, COALESCE(NULLIF(albumArtist, ''), artist) AS credit FROM tracks"
        )
        for row in filed {
            let album: String = row["albumTitle"]
            let credit: String = row["credit"]
            let cut = LibraryHygiene.primaryArtist(credit)
            let whole = ArtistNames.act(credit)
            guard cut != whole else { continue }
            for title in Set([album, LibraryHygiene.releaseTitle(album)]) {
                try db.execute(sql: handOverSQL, arguments: ["title": title, "cut": cut, "whole": whole])
            }
        }
    }
}
