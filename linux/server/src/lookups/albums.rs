//! The album and artist lane: a cover, year and genre for every album whose
//! files lack them, and a photo of every artist, each looked up once and kept
//! in the library database the way the Linux client keeps its own
//! (`albumInfo`, `enrichmentState`), so `getCoverArt`, `getAlbum` and every
//! album list serve them to every device.

use std::collections::HashSet;
use std::path::PathBuf;

use chrono::Utc;
use flaccy_library::db::Db;
use flaccy_library::{embedded_picture, logger};
use flaccy_shared::enrichment_job::{self as job, EnrichmentRecord, Failure, Fields, Scope};

use super::progress::Tally;
use super::sources::LookupSources;
use crate::cover;
use crate::state::AppState;

/// One album the lane may look up.
#[derive(Clone, Debug)]
pub struct AlbumJob {
    pub title: String,
    pub artist: String,
    /// Known as well when somebody said the album has none.
    pub year_known: bool,
    pub genre_known: bool,
    pub first_song: Option<PathBuf>,
    /// Whether the plan already counted the album's cover as found, so settling
    /// it does not count the same cover twice.
    pub cover_counted: bool,
    pub art_keys: Vec<(String, String)>,
}

/// One artist the lane may look up.
#[derive(Clone, Debug)]
pub struct ArtistJob {
    pub name: String,
}

/// The work of one pass and the counts it starts from.
#[derive(Default)]
pub struct Plan {
    pub albums: Vec<AlbumJob>,
    pub artists: Vec<ArtistJob>,
    pub album_tally: Tally,
    pub artist_tally: Tally,
}

/// What looking up one album or artist did.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Settled {
    /// It now has what was looked for: a cover for an album, a photo for an artist.
    pub found: bool,
    /// Something the library shows changed.
    pub changed: bool,
    /// Nobody could be asked, or what they said could not be kept.
    pub in_vain: bool,
}

/// Every album and artist due for a lookup, newest albums first so what was
/// just added gets its cover soonest. Reads the catalog and the database; call
/// it off the runtime.
pub fn plan(state: &AppState) -> Plan {
    let now = Utc::now();
    let root = state.music_root().to_path_buf();
    let photos = state.0.store.artists_with_photos();
    let catalog = state.catalog();
    let db = state.db();
    let mut plan = Plan::default();

    let mut albums: Vec<_> = catalog.albums().iter().collect();
    albums.sort_by_key(|album| std::cmp::Reverse(album.created));
    for album in albums {
        plan.album_tally.total += 1;
        let first_song = catalog.album_songs(album).next().map(|song| song.row.abs_path(&root));
        let has_cover = has_cover(&db, &album.art_keys, first_song.as_deref());
        if has_cover {
            plan.album_tally.found += 1;
        }
        let record = db.fetch_enrichment_record(Scope::Album, &job::key_album(&album.title, &album.artist));
        if !job::is_due(record.as_ref(), Scope::Album, now) {
            continue;
        }
        plan.album_tally.waiting += 1;
        let known = db.album_info_status(&album.title, &album.artist);
        plan.albums.push(AlbumJob {
            title: album.title.clone(),
            artist: album.artist.clone(),
            year_known: album.year.is_some() || known.as_ref().is_some_and(|known| known.year_known),
            genre_known: album.genre.is_some() || known.is_some_and(|known| known.genre_known),
            first_song,
            art_keys: album.art_keys.clone(),
            cover_counted: has_cover,
        });
    }

    let mut seen = HashSet::new();
    for artist in catalog.artists() {
        if artist.name.trim().is_empty() || !seen.insert(job::key_artist(&artist.name)) {
            continue;
        }
        plan.artist_tally.total += 1;
        let record = db.fetch_enrichment_record(Scope::Artist, &job::key_artist(&artist.name));
        if !job::is_due(record.as_ref(), Scope::Artist, now) {
            plan.artist_tally.found += usize::from(photos.contains(&artist.name));
            continue;
        }
        plan.artist_tally.waiting += 1;
        plan.artists.push(ArtistJob { name: artist.name.clone() });
    }
    plan
}

/// Whether a device asking for the album's cover gets one: a cover the library
/// keeps, or one embedded in its first song, the way `getCoverArt` looks. The
/// file is read only when the library keeps none.
fn has_cover(db: &Db, art_keys: &[(String, String)], first_song: Option<&std::path::Path>) -> bool {
    art_keys
        .iter()
        .any(|(title, artist)| db.has_album_cover(title, artist))
        || first_song.is_some_and(|path| embedded_picture::read(path).is_some())
}

/// Looks one album up and keeps what was found. An album that already has a
/// cover (stored, or embedded in its files) and a year, and whose genre is known
/// or was asked about before, is settled without a single request.
pub fn look_up_album(db: &Db, sources: &dyn LookupSources, album: &AlbumJob) -> Settled {
    let now = Utc::now();
    let key = job::key_album(&album.title, &album.artist);
    let mut record = db
        .fetch_enrichment_record(Scope::Album, &key)
        .unwrap_or_else(|| EnrichmentRecord::new(Scope::Album, key));
    let has_cover = has_cover(db, &album.art_keys, album.first_song.as_deref());

    let known = fields(&[
        (has_cover, Fields::COVER),
        (album.year_known, Fields::YEAR),
        (album.genre_known, Fields::GENRE),
    ])
    .union(record.fields.genre_asked());
    if known.settled().contains(Fields::required(Scope::Album)) {
        job::apply(&mut record, Scope::Album, known, None, now);
        keep_album(db, album, &AlbumFound::default(), &record);
        return Settled { found: true, ..Settled::default() };
    }

    let answer = sources.album(&album.artist, &album.title, !has_cover);
    let found = AlbumFound {
        year: answer.year.filter(|_| !album.year_known),
        genre: answer.genre.filter(|_| !album.genre_known),
        cover: answer.cover.filter(|data| cover::content_type(data).starts_with("image/")),
        mbid: answer.mbid,
    };
    let resolved = known.union(fields(&[
        (found.cover.is_some(), Fields::COVER),
        (found.year.is_some(), Fields::YEAR),
        (found.genre.is_some(), Fields::GENRE),
        (found.mbid.is_some(), Fields::MBID),
    ]));
    let failure = answer.attempt.verdict(resolved, Scope::Album);
    job::apply(&mut record, Scope::Album, resolved, failure, now);
    if !keep_album(db, album, &found, &record) {
        return Settled { found: has_cover, changed: false, in_vain: true };
    }
    let changed = found.year.is_some() || found.genre.is_some() || found.cover.is_some();
    if changed {
        logger::info(
            "lookups",
            &format!(
                "{} — {}: {}",
                album.artist,
                album.title,
                [
                    found.cover.as_ref().map(|_| "cover".to_owned()),
                    found.year.as_ref().map(|year| format!("year {year}")),
                    found.genre.as_ref().map(|genre| format!("genre {genre}")),
                ]
                .into_iter()
                .flatten()
                .collect::<Vec<_>>()
                .join(", ")
            ),
        );
    }
    Settled { found: has_cover || found.cover.is_some(), changed, in_vain: failure == Some(Failure::Transport) }
}

/// Looks one artist's photo up and keeps it in the server's own table. A photo
/// kept from before goes when every source answered and none has one.
pub fn look_up_artist(state: &AppState, db: &Db, sources: &dyn LookupSources, artist: &ArtistJob) -> Settled {
    let now = Utc::now();
    let key = job::key_artist(&artist.name);
    let mut record = db
        .fetch_enrichment_record(Scope::Artist, &key)
        .unwrap_or_else(|| EnrichmentRecord::new(Scope::Artist, key));
    let answer = sources.artist(&artist.name);
    let photo = answer.photo.filter(|photo| cover::content_type(&photo.data).starts_with("image/"));
    let resolved = fields(&[(photo.is_some(), Fields::ARTIST_IMAGE)]);
    let failure = answer.attempt.verdict(resolved, Scope::Artist);
    let kept = state.0.store.artist_photo(&artist.name);
    let data = photo.as_ref().map(|photo| &photo.data);
    let changed = failure.is_none_or(|failure| failure == Failure::NotFound) && data != kept.as_ref();
    if changed {
        if let Err(err) = state.0.store.keep_artist_photo(&artist.name, data.map(Vec::as_slice)) {
            logger::error("lookups", &format!("could not keep the photo of {}: {err}", artist.name));
            return Settled { in_vain: true, ..Settled::default() };
        }
    }
    job::apply(&mut record, Scope::Artist, resolved, failure, now);
    let url = photo.as_ref().map(|photo| photo.url.as_str());
    if let Err(err) = db.commit_artist_enrichment(&artist.name, None, url, None, &record) {
        logger::error("lookups", &format!("could not record the lookup of {}: {err}", artist.name));
    }
    Settled { found: photo.is_some(), changed, in_vain: failure == Some(Failure::Transport) }
}

/// What a lookup adds to an album: only what its files did not say.
#[derive(Default)]
struct AlbumFound {
    year: Option<String>,
    genre: Option<String>,
    cover: Option<Vec<u8>>,
    mbid: Option<String>,
}

/// Writes the answer and the attempt in one transaction; `false` when the
/// database refused, in which case nothing was recorded and the album stays due.
fn keep_album(db: &Db, album: &AlbumJob, found: &AlbumFound, record: &EnrichmentRecord) -> bool {
    match db.commit_album_enrichment(
        &album.title,
        &album.artist,
        found.year.as_deref(),
        found.genre.as_deref(),
        None,
        found.cover.as_deref(),
        found.mbid.as_deref(),
        record,
    ) {
        Ok(()) => true,
        Err(err) => {
            logger::error("lookups", &format!("could not keep what was found for {}: {err}", album.title));
            false
        }
    }
}

fn fields(pairs: &[(bool, Fields)]) -> Fields {
    let mut fields = Fields::NONE;
    for (present, field) in pairs {
        if *present {
            fields.form_union(*field);
        }
    }
    fields
}
