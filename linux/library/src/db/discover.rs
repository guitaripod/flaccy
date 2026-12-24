//! What Discover reads of the person and writes for them: how often each
//! credit was played, and the Wantlist lines they asked for themselves.
//! Mirrors `playsByCredit` in `DatabaseManager+ArtistListening.swift` and
//! `wantByHand` in `DatabaseManager+Wantlist.swift`.

use rusqlite::params;

use super::{now_string, string_from_unix, Db, WantlistItemRow};
use crate::discover::Plays;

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
