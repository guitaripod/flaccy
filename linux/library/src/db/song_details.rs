//! The year and the genres each song's own file states, kept in its row. An
//! album shows them wherever neither the person nor a lookup has named its own
//! (`albumInfo`). Both columns are NULL until the file has been asked and empty
//! when it names none. Mirrors `DatabaseManager+SongDetails.swift`.

use super::Db;
use crate::hygiene::artist_key;
use crate::keys::release_title;
use flaccy_shared::album_credit::release_scope;
use flaccy_shared::genres;
use flaccy_shared::song_details::{album_genre, album_year, SongDetails};
use rusqlite::{params, Connection, Row};
use std::collections::BTreeSet;

pub(super) fn migrate(conn: &Connection) {
    for column in ["taggedYear TEXT", "taggedGenre TEXT"] {
        let _ = conn.execute(&format!("ALTER TABLE tracks ADD COLUMN {column}"), []);
    }
}

/// The details in the two columns of `row` that start at `index`.
pub(super) fn stated(row: &Row, index: usize) -> rusqlite::Result<SongDetails> {
    let text = |index| row.get::<_, Option<String>>(index).map(|text| text.filter(|text| !text.is_empty()));
    Ok(SongDetails { year: text(index)?, genre: text(index + 1)? })
}

/// What a detail is stored as once its file has been asked.
pub(super) fn stored(detail: &Option<String>) -> &str {
    detail.as_deref().unwrap_or("")
}

/// The year and the genres the songs of a release state, `title` being its name
/// on the album page or in a song's tag and `artist` its credit or one of its
/// performers.
pub(super) fn of_release(conn: &Connection, title: &str, artist: &str) -> rusqlite::Result<SongDetails> {
    if title.is_empty() {
        return Ok(SongDetails::default());
    }
    let mut stmt = conn.prepare_cached(
        "SELECT albumTitle, artist, COALESCE(NULLIF(albumArtist, ''), artist), taggedYear, taggedGenre
         FROM tracks WHERE albumTitle BETWEEN ?1 AND ?1 || char(1114111) ORDER BY id",
    )?;
    let mut songs: Vec<(String, String, SongDetails)> = Vec::new();
    for row in stmt.query_map(params![title], |row| {
        Ok((row.get::<_, String>(0)?, row.get(1)?, row.get(2)?, stated(row, 3)?))
    })? {
        let (album, performer, credit, details) = row?;
        if album == title || release_title(&album) == title {
            songs.push((performer, credit, details));
        }
    }
    let wanted = artist_key(artist);
    let credits: BTreeSet<&str> = songs
        .iter()
        .filter(|(performer, credit, _)| artist_key(performer) == wanted || artist_key(credit) == wanted)
        .map(|(_, credit, _)| credit.as_str())
        .collect();
    let release = || songs.iter().filter(|(_, credit, _)| credits.contains(credit.as_str())).map(|(_, _, details)| details);
    Ok(SongDetails {
        year: album_year(release().filter_map(|song| song.year.as_deref())),
        genre: album_genre(release().filter_map(|song| song.genre.as_deref())),
    })
}

/// The songs of the music folder that make up one release while its files are
/// read again: `?1` is their album title, `?2` and `?3` the credits the song just
/// read had and has, `?4` its folder with the closing slash. The folder counts
/// because new tags can take a song's credit away until the whole library is on
/// the table again (`Db::resolve_album_credits`).
const RELEASE: &str = "FROM tracks WHERE albumTitle = ?1 AND remoteServer IS NULL AND (
     COALESCE(NULLIF(albumArtist, ''), artist) IN (?2, ?3)
     OR rtrim(fileURL, replace(fileURL, '/', '')) = ?4)";

/// One thing a song's tags can say about its album: the column that holds it in
/// `albumInfo` and in `tracks`, what the song said before and says now, and when
/// two answers are the same one.
struct Statement<'a> {
    known: &'static str,
    tagged: &'static str,
    before: Option<&'a str>,
    now: Option<&'a str>,
    says_the_same: fn(&str, &str) -> bool,
}

/// Lets go of the year or the genres the album of the song at `path` was given
/// by a lookup or by hand once most of its songs state others and this one did
/// not before: whoever changed the tags has said what the album is. `credit` is
/// what the song was filed under and `before` what it stated until now, `None`
/// for one never asked.
pub(super) fn follow_new_tags(
    conn: &Connection,
    path: &str,
    credit: &str,
    before: Option<&SongDetails>,
    now: &SongDetails,
) -> rusqlite::Result<()> {
    let Some(before) = before else {
        return Ok(());
    };
    let statements = [
        Statement {
            known: "year",
            tagged: "taggedYear",
            before: before.year.as_deref(),
            now: now.year.as_deref(),
            says_the_same: |a, b| a == b,
        },
        Statement {
            known: "genre",
            tagged: "taggedGenre",
            before: before.genre.as_deref(),
            now: now.genre.as_deref(),
            says_the_same: names_the_same_genres,
        },
    ];
    for Statement { known, tagged, before, now, says_the_same } in statements {
        let Some(now) = now.filter(|now| before != Some(now)) else {
            continue;
        };
        let (title, new_credit): (String, String) = conn.query_row(
            "SELECT albumTitle, COALESCE(NULLIF(albumArtist, ''), artist) FROM tracks WHERE fileURL = ?1",
            params![path],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )?;
        let folder = release_scope(path).map(|folder| format!("{folder}/"));
        let is_shared: bool = conn.query_row(
            &format!("SELECT 2 * TOTAL({tagged} IS ?5) > COUNT(*) {RELEASE}"),
            params![title, credit, new_credit, folder, now],
            |row| row.get(0),
        )?;
        if !is_shared {
            continue;
        }
        let mut given = conn.prepare(&format!(
            "SELECT id, {known} FROM albumInfo
             WHERE {known} IS NOT NULL AND title IN (?1, ?5) AND (artist = ?2
                 OR artist IN (SELECT artist {RELEASE})
                 OR artist IN (SELECT COALESCE(NULLIF(albumArtist, ''), artist) {RELEASE}))"
        ))?;
        let given: Vec<(i64, String)> = given
            .query_map(params![title, credit, new_credit, folder, release_title(&title)], |row| Ok((row.get(0)?, row.get(1)?)))?
            .collect::<rusqlite::Result<_>>()?;
        for (id, _) in given.iter().filter(|(_, text)| !says_the_same(text, now)) {
            conn.execute(&format!("UPDATE albumInfo SET {known} = NULL WHERE id = ?1"), params![id])?;
        }
    }
    Ok(())
}

fn names_the_same_genres(a: &str, b: &str) -> bool {
    let keys = |text: &str| -> BTreeSet<String> { genres::names(Some(text), &[]).iter().map(|name| genres::key(name)).collect() };
    keys(a) == keys(b)
}

impl Db {
    /// The songs of the music folder whose tags have not been asked for a year
    /// and a genre, by path.
    pub fn paths_without_details(&self) -> rusqlite::Result<Vec<String>> {
        let mut stmt = self
            .conn
            .prepare("SELECT fileURL FROM tracks WHERE taggedGenre IS NULL AND remoteServer IS NULL ORDER BY fileURL")?;
        let paths = stmt.query_map([], |row| row.get(0))?;
        paths.collect()
    }

    /// Whether a song of the music folder is still to be asked. Until then nobody
    /// else is asked about its album.
    pub fn has_unasked_songs(&self) -> bool {
        self.conn
            .prepare_cached("SELECT 1 FROM tracks WHERE taggedGenre IS NULL AND remoteServer IS NULL")
            .and_then(|mut statement| statement.exists([]))
            .unwrap_or(true)
    }

    /// Keeps what the files of songs already in the library state, by path.
    pub fn keep_song_details(&self, songs: &[(String, SongDetails)]) -> rusqlite::Result<()> {
        let transaction = self.conn.unchecked_transaction()?;
        {
            let mut update =
                transaction.prepare("UPDATE tracks SET taggedYear = ?1, taggedGenre = ?2 WHERE fileURL = ?3 AND taggedGenre IS NULL")?;
            for (path, details) in songs {
                update.execute(params![stored(&details.year), stored(&details.genre), path])?;
            }
        }
        transaction.commit()
    }
}

#[cfg(test)]
mod tests {
    use super::super::cleanup_tests::{insert_credited, TempDb};
    use super::*;
    use crate::db::NewTrack;
    use crate::library;
    use flaccy_shared::enrichment_job::{key_album, Fields};

    fn details(year: &str, genre: &str) -> SongDetails {
        let text = |text: &str| (!text.is_empty()).then(|| text.to_string());
        SongDetails { year: text(year), genre: text(genre) }
    }

    fn song(path: &str, artist: &str, album: &str, credit: Option<&str>, tagged: SongDetails) -> NewTrack {
        NewTrack {
            rel_path: path.into(),
            title: path.into(),
            artist: artist.into(),
            album: album.into(),
            album_artist: credit.map(str::to_string),
            track_number: 1,
            duration: 100.0,
            codec: None,
            bit_depth: None,
            sample_rate: None,
            channels: None,
            artwork: None,
            signature: None,
            fingerprint: None,
            tagged,
        }
    }

    /// The year and genre the library shows for the album titled `title`.
    fn shown(db: &Db, title: &str) -> SongDetails {
        let library = library::load(db, false);
        let album = library.albums.iter().find(|album| album.title == title).expect("the album");
        SongDetails { year: album.year.clone(), genre: album.genre.clone() }
    }

    fn look_up(db: &Db, title: &str, artist: &str, year: Option<&str>, genre: Option<&str>) {
        db.apply_album_enrichment(title, artist, year, genre, None, None, None).expect("a lookup's answer");
    }

    /// Mirrors `testAnAlbumShowsWhatItsSongsStateUntilSomebodySaysOtherwise`.
    #[test]
    fn an_album_shows_what_its_songs_state_until_somebody_says_otherwise() {
        let temp = TempDb::open();
        let db = &temp.db;
        for (number, tagged) in [details("1973", "Rock; Pop"), details("1973", "Rock"), details("", "")].into_iter().enumerate() {
            db.insert_track(&song(&format!("Tide/{number}.flac"), "Band", "Tide", None, tagged)).expect("insert");
        }
        assert_eq!(shown(db, "Tide"), details("1973", "Rock; Pop"));
        let ids: Vec<i64> = db.fetch_all_tracks().iter().map(|track| track.id).collect();
        assert_eq!(db.fetch_all_tracks()[1].tagged, details("1973", "Rock"));

        look_up(db, "Tide", "Band", Some("1974"), None);
        assert_eq!(shown(db, "Tide"), details("1974", "Rock; Pop"));
        db.set_album_details(&ids, "Tide", "Band", Some(None), Some(Some("Soul"))).expect("by hand");
        assert_eq!(shown(db, "Tide"), details("", "Soul"));
        look_up(db, "Tide", "Band", Some("1974"), Some("Funk"));
        assert_eq!(shown(db, "Tide"), details("", "Soul"));
    }

    /// Mirrors `testWhatIsKnownAboutAnAlbumCountsWhatItsSongsState`.
    #[test]
    fn what_is_known_about_an_album_counts_what_its_songs_state() {
        let temp = TempDb::open();
        let db = &temp.db;
        let various = Some("Various Artists");
        for track in [
            song("Score/1.flac", "One", "Score (Disc 1)", various, details("1999", "")),
            song("Score/2.flac", "Two", "Score (Disc 2)", various, details("", "Score")),
            song("Other/1.flac", "One", "Score", Some("One"), details("1950", "Swing")),
            song("Plain/1.flac", "Three", "Plain", None, details("", "")),
            song("Scores/1.flac", "Two", "Scores", None, details("1960", "Jazz")),
        ] {
            db.insert_track(&track).expect("insert");
        }
        let known = |title: &str, artist: &str| {
            db.album_info_status(title, artist).map(|status| (status.year, status.year_known, status.genre, status.genre_known))
        };
        let text = |text: &str| Some(text.to_string());
        assert_eq!(known("Score", "Various Artists"), Some((text("1999"), true, text("Score"), true)));
        assert_eq!(known("Score", "two"), Some((text("1999"), true, text("Score"), true)));
        assert_eq!(known("Score (Disc 1)", "One"), Some((text("1999"), true, None, false)));
        assert_eq!(known("Score", "Nobody"), None);
        assert_eq!(known("Plain", "Three"), None);
        assert_eq!(known("", "Two"), None);

        look_up(db, "Plain", "Three", None, Some("Folk"));
        assert_eq!(known("Plain", "Three"), Some((None, false, text("Folk"), true)));
        let plain = db.fetch_all_tracks().into_iter().find(|track| track.album == "Plain").expect("the song").id;
        db.set_album_details(&[plain], "Plain", "Three", Some(None), None).expect("by hand");
        assert_eq!(known("Plain", "Three"), Some((None, true, text("Folk"), true)));
    }

    /// Mirrors `testASongFromBeforeIsAskedOnce`.
    #[test]
    fn a_song_from_before_is_asked_once() {
        let temp = TempDb::open();
        let db = &temp.db;
        for path in ["b.flac", "a.flac", "c.flac"] {
            insert_credited(db, path, "Band", "Tide", None);
        }
        assert!(db.paths_without_details().expect("paths").is_empty(), "a scan asks as it reads the tags");
        assert!(!db.has_unasked_songs());
        db.conn.execute("UPDATE tracks SET taggedYear = NULL, taggedGenre = NULL", []).expect("an older library");
        db.conn.execute("UPDATE tracks SET remoteServer = 'home' WHERE fileURL = 'c.flac'", []).expect("a server's song");
        assert_eq!(db.paths_without_details().expect("paths"), ["a.flac", "b.flac"]);

        db.keep_song_details(&[("a.flac".into(), details("1999", "")), ("gone.flac".into(), details("1", "x"))]).expect("kept");
        assert_eq!(db.paths_without_details().expect("paths"), ["b.flac"]);
        assert!(db.has_unasked_songs());
        db.keep_song_details(&[("a.flac".into(), details("2000", "Pop")), ("b.flac".into(), details("", ""))]).expect("kept");
        assert!(db.paths_without_details().expect("paths").is_empty());
        assert!(!db.has_unasked_songs());
        assert_eq!(shown(db, "Tide"), details("1999", ""));
    }

    /// Mirrors `testWhatAServerSaysFillsOnlyWhatTheSongsHereDoNotState`.
    #[test]
    fn what_a_server_says_fills_only_what_the_songs_here_do_not_state() {
        let temp = TempDb::open();
        let db = &temp.db;
        db.insert_track(&song("1.flac", "Band", "Tide", None, details("", "Jazz"))).expect("insert");
        db.insert_track(&song("2.flac", "Band", "Reef", None, details("1959", "Jazz"))).expect("insert");
        let said = |path: &str, year: &str, genre: &str| (path.to_string(), Some(year.to_string()), Some(genre.to_string()));
        let adopted = db.adopt_server_album_details(&[said("1.flac", "1960", "Pop"), said("2.flac", "1960", "Pop"), said("gone.flac", "1", "x")]);
        assert_eq!(adopted.expect("adopted"), 1);
        assert_eq!(shown(db, "Tide"), details("1960", "Jazz"));
        assert_eq!(shown(db, "Reef"), details("1959", "Jazz"));
        assert!(!db.album_meta().contains_key(&("Reef".to_string(), "Band".to_string())));
    }

    /// New tags are news only while the row still holds the old ones.
    #[test]
    fn a_song_read_again_is_kept_whole_or_not_at_all() {
        let temp = TempDb::open();
        let db = &temp.db;
        db.insert_track(&song("1.flac", "Band", "Tide", None, details("2011", "Rock"))).expect("insert");
        look_up(db, "Tide", "Band", Some("1999"), None);
        db.conn
            .execute_batch("CREATE TEMP TRIGGER full BEFORE UPDATE ON albumInfo BEGIN SELECT RAISE(ABORT, 'the disk is full'); END")
            .expect("a full disk");
        let retagged = song("1.flac", "Band", "Tide", None, details("1973", "Rock"));
        assert!(db.refresh_track_in_place(&retagged).is_err());
        assert_eq!(db.fetch_all_tracks()[0].tagged, details("2011", "Rock"));

        db.conn.execute_batch("DROP TRIGGER full").expect("room again");
        db.refresh_track_in_place(&retagged).expect("refresh");
        assert_eq!(shown(db, "Tide"), details("1973", "Rock"));
    }

    /// Mirrors `testNewTagsTakeThePlaceOfWhatAnAlbumWasGivenOnceMostOfItSaysSo`.
    #[test]
    fn new_tags_take_the_place_of_what_an_album_was_given_once_most_of_it_says_so() {
        let temp = TempDb::open();
        let db = &temp.db;
        let retag = |number: usize, album: &str, tagged: SongDetails| {
            db.refresh_track_in_place(&song(&format!("Tide/{number}.flac"), "Band", album, Some("Band"), tagged)).expect("refresh");
        };
        for number in 0..4 {
            db.insert_track(&song(&format!("Tide/{number}.flac"), "Band", "Tide", Some("Band"), details("2011", "Rock"))).expect("insert");
        }
        look_up(db, "Tide", "Band", Some("1999"), Some("rock & roll; Pop"));

        retag(0, "Tide", details("2011", "Rock"));
        assert_eq!(shown(db, "Tide"), details("1999", "rock & roll; Pop"), "tags that say the same change nothing");
        for number in 0..2 {
            retag(number, "Tide", details("1973", "Pop; Rock and Roll"));
            assert_eq!(shown(db, "Tide"), details("1999", "rock & roll; Pop"), "half the songs do not speak for the album");
        }
        retag(2, "Tide", details("1973", "Pop; Rock and Roll"));
        assert_eq!(shown(db, "Tide"), details("1973", "rock & roll; Pop"), "the same genres in other words are no news");
        for number in 0..3 {
            retag(number, "Tide", details("", "Soul"));
        }
        assert_eq!(shown(db, "Tide"), details("2011", "Soul"));

        look_up(db, "Reef", "Band", Some("1980"), Some("Jazz"));
        retag(3, "Reef", details("2005", "Funk"));
        assert_eq!(shown(db, "Reef"), details("1980", "Jazz"), "a song that joins an album says nothing against it");
    }

    /// Mirrors `testNewTagsSpeakForACompilationWhoseTagsNameNoCredit`.
    #[test]
    fn new_tags_speak_for_a_compilation_whose_tags_name_no_credit() {
        let temp = TempDb::open();
        let db = &temp.db;
        let performers = ["Ada", "Bo", "Cy", "Di"];
        let read = |number: usize, credit: Option<&str>, tagged: SongDetails| {
            song(&format!("Score/{number}.flac"), performers[number], "Score", credit, tagged)
        };
        for number in 0..4 {
            db.insert_track(&read(number, None, details("2011", ""))).expect("insert");
        }
        db.insert_track(&song("Other/1.flac", "Ada", "Score", Some("Ada"), details("", ""))).expect("another album of that title");
        db.resolve_album_credits();
        for artist in ["Various Artists", "Ada", "Bo"] {
            look_up(db, "Score", artist, Some("2007"), None);
        }

        for (number, performer) in performers.into_iter().enumerate().take(2) {
            db.refresh_track_in_place(&read(number, Some(performer), details("1999", ""))).expect("refresh");
        }
        let year = |artist: &str| db.album_meta()[&("Score".to_string(), artist.to_string())].0.clone();
        assert_eq!(year("Various Artists").as_deref(), Some("2007"), "half the songs do not speak for the album");
        assert_eq!(year("Bo").as_deref(), Some("2007"), "a song without its credit is not an album of its own");
        db.refresh_track_in_place(&read(2, None, details("1999", ""))).expect("refresh");
        assert_eq!(["Various Artists", "Ada", "Bo"].map(year), [None, None, None]);
    }

    /// Mirrors `testASongNeverAskedBeforeLeavesWhatItsAlbumWasGiven`.
    #[test]
    fn a_song_never_asked_before_leaves_what_its_album_was_given() {
        let temp = TempDb::open();
        let db = &temp.db;
        insert_credited(db, "1.flac", "Band", "Tide", Some("Band"));
        db.conn.execute("UPDATE tracks SET taggedYear = NULL, taggedGenre = NULL", []).expect("an older library");
        look_up(db, "Tide", "Band", Some("1999"), Some("Rock"));
        db.refresh_track_in_place(&song("1.flac", "Band", "Tide", Some("Band"), details("2011", "Pop"))).expect("refresh");
        assert_eq!(shown(db, "Tide"), details("1999", "Rock"));
        assert_eq!(db.fetch_all_tracks()[0].tagged, details("2011", "Pop"));
    }

    /// Mirrors `testAnOlderLibraryIsNotAskedAboutTheGenresItWasAskedAbout`.
    #[test]
    fn an_older_library_is_not_asked_about_the_genres_it_was_asked_about() {
        let temp = TempDb::open();
        let settled = key_album("Tide", "Band");
        temp.db
            .conn
            .execute("INSERT INTO enrichmentState (scope, key, version, status, fields) VALUES ('album', ?1, 1, 1, 3)", params![settled])
            .expect("an album that was looked up");
        temp.db.conn.pragma_update(None, "user_version", 6).expect("an older database");
        temp.db.run_staged_backfills().expect("stage 7");
        let fields: i64 = temp
            .db
            .conn
            .query_row("SELECT fields FROM enrichmentState WHERE key = ?1", params![settled], |row| row.get(0))
            .expect("the album's state");
        assert_eq!(fields, 3 | Fields::GENRE_ASKED.0);
    }
}
