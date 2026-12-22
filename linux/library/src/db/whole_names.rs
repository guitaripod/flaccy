//! Hands what was looked up for a release to the name it is shown under now.

use std::collections::HashSet;

use rusqlite::params;

use super::Db;
use crate::{artist_names, hygiene, keys};

/// Fills the row of a title under one artist from its row under another. What
/// the first row already says stays.
const HAND_OVER_SQL: &str = "
    INSERT INTO albumInfo (title, artist, coverArtURL, coverArtData, customCoverData, musicBrainzID, year, genre)
    SELECT title, ?3, coverArtURL, coverArtData, customCoverData, musicBrainzID, year, genre
    FROM albumInfo WHERE title = ?1 AND artist = ?2
    ON CONFLICT(title, artist) DO UPDATE SET
        coverArtURL = COALESCE(albumInfo.coverArtURL, excluded.coverArtURL),
        coverArtData = COALESCE(albumInfo.coverArtData, excluded.coverArtData),
        customCoverData = COALESCE(albumInfo.customCoverData, excluded.customCoverData),
        musicBrainzID = COALESCE(albumInfo.musicBrainzID, excluded.musicBrainzID),
        year = COALESCE(albumInfo.year, excluded.year),
        genre = COALESCE(albumInfo.genre, excluded.genre)";

impl Db {
    /// Gives a release by two artists the cover, year and genre an older version
    /// found for it. Until Flaccy 2.4.1 a name ended at the first word that can
    /// join two artists, so what was found for Lou Reed & Metallica was stored
    /// under Lou Reed. Nothing asks for it there any more, and the release
    /// stood bare until a lookup had answered again. Mirrors
    /// `DatabaseManager.handFactsToWholeNames` on the Apple clients.
    pub(crate) fn hand_facts_to_whole_names(&self) -> Result<(), rusqlite::Error> {
        let filed: Vec<(String, String)> = self
            .conn
            .prepare("SELECT DISTINCT albumTitle, COALESCE(NULLIF(albumArtist, ''), artist) FROM tracks")?
            .query_map([], |row| Ok((row.get(0)?, row.get(1)?)))?
            .collect::<Result<_, _>>()?;
        let mut hand_over = self.conn.prepare(HAND_OVER_SQL)?;
        for (album, credit) in &filed {
            let (cut, whole) = (hygiene::primary_artist_slice(credit), artist_names::act(credit));
            if cut == whole {
                continue;
            }
            for title in HashSet::from([album.clone(), keys::release_title(album)]) {
                hand_over.execute(params![title, cut, whole])?;
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::super::cleanup_tests::{insert_credited, TempDb};
    use super::*;
    use crate::library;

    fn store(db: &Db, title: &str, artist: &str, cover: Option<&[u8]>, year: Option<&str>, genre: Option<&str>) {
        db.conn
            .execute(
                "INSERT INTO albumInfo (title, artist, coverArtData, year, genre) VALUES (?1, ?2, ?3, ?4, ?5)",
                params![title, artist, cover, year, genre],
            )
            .expect("album facts insert");
    }

    /// The album shown as `title`: its artist, year, genre and cover.
    fn shown(db: &Db, title: &str) -> (String, Option<String>, Option<String>, Option<Vec<u8>>) {
        let library = library::load(db, false);
        let album = library.albums.iter().find(|album| album.title == title).expect("the album");
        let cover = db.fetch_album_artwork(&album.title, &album.artist);
        (album.artist.clone(), album.year.clone(), album.genre.clone(), cover)
    }

    fn upgrade(db: &Db) {
        db.conn.pragma_update(None, "user_version", 5).expect("an older database");
        db.run_staged_backfills().expect("stage 6");
    }

    /// Mirrors `testWhatWasFoundUnderACutNameDressesTheReleaseUnderItsWholeOne`.
    #[test]
    fn what_was_found_under_a_cut_name_dresses_the_release_under_its_whole_one() {
        let temp = TempDb::open();
        let db = &temp.db;
        insert_credited(db, "Lulu/1.flac", "Lou Reed & Metallica", "Lulu", None);
        insert_credited(db, "Hours/1.flac", "Skrillex & Damian Marley", "Hours (Disc 1)", None);
        insert_credited(db, "Hours/2.flac", "Skrillex & Damian Marley", "Hours (Disc 2)", None);
        insert_credited(db, "Montero/1.flac", "Lil Nas X feat. Cardi B", "Montero", None);
        store(db, "Lulu", "Lou Reed", Some(&[1, 2]), Some("2011"), Some("Metal"));
        store(db, "Hours", "Skrillex", None, Some("2012"), None);
        store(db, "Montero", "Lil Nas", None, Some("2021"), Some("Rap"));
        assert_eq!(shown(db, "Lulu"), ("Lou Reed & Metallica".into(), None, None, None));

        upgrade(db);

        let known = |text: &str| Some(text.to_string());
        assert_eq!(shown(db, "Lulu"), ("Lou Reed & Metallica".into(), known("2011"), known("Metal"), Some(vec![1, 2])));
        assert_eq!(shown(db, "Hours"), ("Skrillex & Damian Marley".into(), known("2012"), None, None));
        assert_eq!(shown(db, "Montero"), ("Lil Nas X".into(), known("2021"), known("Rap"), None));
    }

    /// Mirrors `testWhatAReleaseKnowsUnderItsWholeNameStays`.
    #[test]
    fn what_a_release_knows_under_its_whole_name_stays() {
        let temp = TempDb::open();
        let db = &temp.db;
        insert_credited(db, "Lulu/1.flac", "Lou Reed & Metallica", "Lulu", None);
        insert_credited(db, "Berlin/1.flac", "Lou Reed", "Berlin", None);
        store(db, "Lulu", "Lou Reed", Some(&[1, 2]), Some("1999"), Some("Metal"));
        store(db, "Lulu", "Lou Reed & Metallica", Some(&[3]), Some("2011"), None);
        store(db, "Berlin", "Lou Reed", Some(&[4]), Some("1973"), None);

        upgrade(db);
        upgrade(db);

        let known = |text: &str| Some(text.to_string());
        assert_eq!(shown(db, "Lulu"), ("Lou Reed & Metallica".into(), known("2011"), known("Metal"), Some(vec![3])));
        assert_eq!(shown(db, "Berlin"), ("Lou Reed".into(), known("1973"), None, Some(vec![4])));
        let rows: i64 = db.conn.query_row("SELECT COUNT(*) FROM albumInfo", [], |row| row.get(0)).expect("count");
        assert_eq!(rows, 3);
    }
}
