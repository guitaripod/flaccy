//! What Discover reads of the person and writes for them: how often each
//! credit was played, the Wantlist lines they asked for themselves, and the
//! albums they said they own elsewhere. Mirrors `playsByCredit` in
//! `DatabaseManager+ArtistListening.swift`, and `wantByHand` and
//! `ownByHand` in `DatabaseManager+Wantlist.swift`.

use rusqlite::{params, OptionalExtension};

use super::{now_string, string_from_unix, Db, WantlistItemRow};
use crate::discover::Plays;

/// The source of a line of the Wantlist that is there because the person said
/// they own the album. Its state is `acquired`, so nothing suggests it again.
pub const OWNED: &str = "owned";

/// How a line of the Wantlist stood before its album was marked as owned.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Before {
    pub state: String,
    pub source: String,
    resolved_at: Option<String>,
}

impl Before {
    /// Whether the person had put it on the Wantlist themselves.
    pub fn was_wanted(&self) -> bool {
        self.state == "wanted" && self.source == "manual"
    }
}

impl Db {
    /// How often each credit was played, in all and since `recent_unix`.
    /// Discover learns from it, on this computer, what suits the person.
    pub fn plays_by_credit(&self, recent_unix: i64) -> rusqlite::Result<Vec<Plays>> {
        let mut statement = self.conn.prepare(
            "SELECT artist, COUNT(*), SUM(timestamp >= ?1) FROM scrobbles
             WHERE suppressed = 0 AND artist <> '' GROUP BY artist",
        )?;
        let rows = statement.query_map([string_from_unix(recent_unix)], |row| {
            Ok(Plays { credit: row.get(0)?, all: row.get(1)?, recent: row.get(2)? })
        })?;
        rows.collect()
    }

    /// Puts `item` on the Wantlist because the person asked for it: over a
    /// suggestion of the same thing, and also when they had taken it off.
    pub fn want_by_hand(&self, item: &WantlistItemRow) -> rusqlite::Result<()> {
        self.conn.execute(
            "INSERT INTO wantlist
             (normKey, kind, title, artist, imageURL, state, source, score, reason, playCount, addedAt, acknowledged)
             VALUES (?1, ?2, ?3, ?4, ?5, 'wanted', 'manual', ?6, ?7, ?8, ?9, 1)
             ON CONFLICT(normKey) DO UPDATE SET
                title = excluded.title, artist = excluded.artist, imageURL = COALESCE(excluded.imageURL, wantlist.imageURL),
                state = 'wanted', source = 'manual', score = excluded.score, reason = excluded.reason,
                playCount = excluded.playCount, addedAt = excluded.addedAt, resolvedAt = NULL, acknowledged = 1",
            params![item.norm_key, item.kind, item.title, item.artist, item.image_url, item.score, item.reason, item.play_count, now_string()],
        )?;
        Ok(())
    }

    /// Notes that the person owns `item` outside of the library, over whatever
    /// the Wantlist said of it, which is answered so it can be put back.
    pub fn own_by_hand(&self, item: &WantlistItemRow) -> rusqlite::Result<Option<Before>> {
        let before = self
            .conn
            .query_row("SELECT state, source, resolvedAt FROM wantlist WHERE normKey = ?1", [&item.norm_key], |row| {
                Ok(Before { state: row.get(0)?, source: row.get(1)?, resolved_at: row.get(2)? })
            })
            .optional()?;
        self.conn.execute(
            "INSERT INTO wantlist
             (normKey, kind, title, artist, imageURL, state, source, score, reason, playCount, addedAt, resolvedAt, acknowledged)
             VALUES (?1, ?2, ?3, ?4, ?5, 'acquired', ?6, ?7, ?8, ?9, ?10, ?10, 1)
             ON CONFLICT(normKey) DO UPDATE SET state = 'acquired', source = excluded.source, resolvedAt = excluded.resolvedAt",
            params![item.norm_key, item.kind, item.title, item.artist, item.image_url, OWNED, item.score, item.reason, item.play_count, now_string()],
        )?;
        Ok(before)
    }

    /// Takes back that the person owns an album: its line goes back to how it
    /// stood `before`, or goes away.
    pub fn disown(&self, norm_key: &str, before: Option<&Before>) -> rusqlite::Result<()> {
        match before {
            Some(before) => self.conn.execute(
                "UPDATE wantlist SET state = ?1, source = ?2, resolvedAt = ?3 WHERE normKey = ?4 AND source = ?5",
                params![before.state, before.source, before.resolved_at, norm_key, OWNED],
            )?,
            None => self.conn.execute("DELETE FROM wantlist WHERE normKey = ?1 AND source = ?2", params![norm_key, OWNED])?,
        };
        Ok(())
    }

    /// Crosses a line off the Wantlist because the person got it. An album is
    /// then theirs in Discover too; a line about a copy the library has already
    /// says nothing new of it.
    pub fn got_wantlist_item(&self, norm_key: &str) -> rusqlite::Result<()> {
        self.conn.execute(
            "UPDATE wantlist SET state = 'acquired', resolvedAt = ?1,
                source = CASE WHEN kind = 'album' AND source NOT IN ('gap', 'upgrade') THEN ?2 ELSE source END
             WHERE normKey = ?3",
            params![now_string(), OWNED, norm_key],
        )?;
        Ok(())
    }

    /// The albums the person said they own outside of the library.
    pub fn fetch_held_albums(&self) -> Vec<WantlistItemRow> {
        self.fetch_wantlist("state = 'acquired' AND source = 'owned' AND kind = 'album'")
    }
}

#[cfg(test)]
mod tests {
    use super::super::cleanup_tests::TempDb;
    use super::*;

    fn album(source: &str, image_url: Option<&str>) -> WantlistItemRow {
        WantlistItemRow {
            norm_key: "album\u{0}novalane\u{0}glassharbour".into(),
            kind: "album".into(),
            title: "Glass Harbour".into(),
            artist: "Nova Lane".into(),
            image_url: image_url.map(str::to_string),
            source: source.into(),
            score: 1.0,
            reason: source.into(),
            play_count: 0,
        }
    }

    #[test]
    fn plays_are_counted_by_credit_with_the_late_ones_apart() {
        let temp = TempDb::open();
        temp.db
            .conn
            .execute_batch(
                "INSERT INTO scrobbles (trackTitle, artist, albumTitle, timestamp, duration, submitted, suppressed)
                 VALUES ('One', 'Nova Lane', '', '2026-01-01 00:00:00.000', 0, 1, 0),
                        ('Two', 'Nova Lane', '', '2026-12-01 00:00:00.000', 0, 1, 0),
                        ('Three', 'Nova Lane', '', '2026-12-02 00:00:00.000', 0, 1, 1),
                        ('Four', 'Ivo', '', '2026-12-03 00:00:00.000', 0, 1, 0),
                        ('Five', '', '', '2026-12-03 00:00:00.000', 0, 1, 0);",
            )
            .unwrap();
        let mut plays = temp.db.plays_by_credit(crate::db::unix_from_string("2026-11-01 00:00:00.000")).unwrap();
        plays.sort_by(|a, b| a.credit.cmp(&b.credit));
        assert_eq!(plays, [Plays { credit: "Ivo".into(), all: 1, recent: 1 }, Plays { credit: "Nova Lane".into(), all: 2, recent: 1 }]);
    }

    #[test]
    fn an_album_taken_off_the_list_can_be_put_back() {
        let temp = TempDb::open();
        let db = &temp.db;
        db.want_by_hand(&album("manual", None)).unwrap();
        db.set_wantlist_state(&album("manual", None).norm_key, "dismissed").unwrap();
        db.merge_wantlist_suggestions(&[album("history", None)]).unwrap();
        assert_eq!(db.fetch_wanted_items().len(), 0);
        db.want_by_hand(&album("manual", None)).unwrap();
        assert_eq!(db.fetch_wanted_items().iter().map(|item| item.source.as_str()).collect::<Vec<_>>(), ["manual"]);
        let resolved: Option<String> = db.conn.query_row("SELECT resolvedAt FROM wantlist", [], |row| row.get(0)).unwrap();
        assert_eq!(resolved, None);
    }

    #[test]
    fn an_album_owned_elsewhere_is_never_suggested_and_goes_back_to_how_it_stood() {
        let temp = TempDb::open();
        let db = &temp.db;
        let key = album("manual", None).norm_key;
        assert_eq!(db.own_by_hand(&album(OWNED, None)).unwrap(), None);
        db.merge_wantlist_suggestions(&[album("history", None)]).unwrap();
        assert_eq!((db.fetch_wanted_items().len(), db.fetch_held_albums().len()), (0, 1));
        db.disown(&key, None).unwrap();
        db.merge_wantlist_suggestions(&[album("history", None)]).unwrap();
        assert_eq!((db.fetch_wanted_items().len(), db.fetch_held_albums().len()), (1, 0), "nothing of it stays");

        let before = db.own_by_hand(&album(OWNED, None)).unwrap();
        assert!(before.as_ref().is_some_and(|before| !before.was_wanted()));
        db.disown(&key, before.as_ref()).unwrap();
        assert_eq!(db.fetch_wanted_items()[0].source, "history");

        db.want_by_hand(&album("manual", None)).unwrap();
        assert!(db.own_by_hand(&album(OWNED, None)).unwrap().is_some_and(|before| before.was_wanted()));
        db.want_by_hand(&album("manual", None)).unwrap();
        db.disown(&key, None).unwrap();
        assert_eq!((db.fetch_wanted_items().len(), db.fetch_held_albums().len()), (1, 0), "wanted again, it is not what is taken back");
    }

    #[test]
    fn an_album_that_was_got_is_owned_and_a_better_copy_of_one_is_not() {
        let temp = TempDb::open();
        let db = &temp.db;
        let better = WantlistItemRow { norm_key: "better".into(), ..album("upgrade", None) };
        let song = WantlistItemRow { norm_key: "song".into(), kind: "track".into(), ..album("history", None) };
        db.merge_wantlist_suggestions(&[album("history", None), better, song]).unwrap();
        for key in [album("history", None).norm_key.as_str(), "better", "song"] {
            db.got_wantlist_item(key).unwrap();
        }
        assert_eq!(db.fetch_wanted_items().len(), 0);
        assert_eq!(db.fetch_held_albums().iter().map(|item| item.norm_key.clone()).collect::<Vec<_>>(), [album("history", None).norm_key]);
    }

    #[test]
    fn asking_for_a_suggestion_makes_it_the_persons_own() {
        let temp = TempDb::open();
        let db = &temp.db;
        db.merge_wantlist_suggestions(&[album("history", Some("https://example.com/cover.jpg"))]).unwrap();
        assert_eq!(db.unseen_wanted_count(), 1);
        db.want_by_hand(&album("manual", None)).unwrap();
        db.merge_wantlist_suggestions(&[album("history", None)]).unwrap();
        let wanted = db.fetch_wanted_items();
        assert_eq!((wanted[0].source.as_str(), wanted[0].image_url.as_deref()), ("manual", Some("https://example.com/cover.jpg")));
        assert_eq!(db.unseen_wanted_count(), 0);
    }
}
