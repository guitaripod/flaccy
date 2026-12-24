//! The pictures a person chose for their albums and playlists, on every linked
//! device: what this computer offers the server, which pictures it still has to
//! fetch, and where a fetched one goes.
//!
//! `sync_covers` remembers, per album or playlist, the picture that is both on
//! this computer and known to the server, so nothing is hashed to find out what
//! changed and a picture the server never took is never cleared by it. Mirrors
//! `ServerSyncAlbumCovers.swift`.

use super::error::Result;
use super::meta;
use super::pending::{self, playlist_key, scalar_key, NewMutation};
use super::songref::song_key_of;
use crate::hygiene::artist_key;
use flaccy_server_core::model::{Playlist, Scalar};
use flaccy_server_core::scalar::validate_scalar;
use flaccy_server_core::stamp::Stamp;
use flaccy_shared::library_edit_sync::{AlbumCoverDocument, ALBUM_COVER_PREFIX};
use rusqlite::{params, params_from_iter, Connection, OptionalExtension};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, BTreeSet, HashMap};

/// The largest picture the server stores.
const MAX_COVER_BYTES: usize = 2 * 1024 * 1024;

/// The `/hello` feature of a server that keeps album pictures.
pub(crate) const FEATURE: &str = "album.covers";

/// An album title and artist a surface asks for a cover by.
pub(crate) type CoverName = (String, String);

/// A picture the server names that this computer does not hold yet.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CoverNeed {
    pub(crate) owner: String,
    /// The SHA-256 the picture is stored under.
    pub hash: String,
}

pub(crate) fn hash_of(bytes: &[u8]) -> String {
    hex::encode(Sha256::digest(bytes))
}

fn fits(bytes: &[u8]) -> bool {
    !bytes.is_empty() && bytes.len() <= MAX_COVER_BYTES
}

/// Remembers whether the server keeps album pictures. Until one does, a cover
/// chosen for an album stays here and is offered the first time one can keep it.
pub(crate) fn note_server(conn: &Connection, keeps_covers: bool) -> Result<()> {
    if keeps_covers {
        meta::set(conn, meta::ALBUM_COVERS, "1")
    } else {
        meta::remove(conn, meta::ALBUM_COVERS)
    }
}

/// True when a chosen album cover is to be recorded: the server keeps them and
/// has been offered the ones chosen before.
pub(crate) fn records_albums(conn: &Connection) -> Result<bool> {
    Ok(meta::get(conn, meta::ALBUM_COVERS)?.is_some() && meta::get(conn, meta::ALBUM_COVERS_IMPORTED)?.is_some())
}

struct Held {
    blob: String,
    names: Vec<CoverName>,
}

fn held(conn: &Connection, owner: &str) -> Result<Option<Held>> {
    let row: Option<(String, String)> = conn
        .prepare_cached("SELECT blob, names_json FROM sync_covers WHERE owner = ?1")?
        .query_row(params![owner], |row| Ok((row.get(0)?, row.get(1)?)))
        .optional()?;
    let Some((blob, names)) = row else {
        return Ok(None);
    };
    Ok(Some(Held { blob, names: serde_json::from_str(&names)? }))
}

fn hold(conn: &Connection, owner: &str, blob: &str, names: &[CoverName]) -> Result<()> {
    conn.prepare_cached(
        "INSERT INTO sync_covers (owner, blob, names_json) VALUES (?1, ?2, ?3)
         ON CONFLICT(owner) DO UPDATE SET blob = excluded.blob, names_json = excluded.names_json",
    )?
    .execute(params![owner, blob, serde_json::to_string(names)?])?;
    Ok(())
}

fn let_go(conn: &Connection, owner: &str) -> Result<()> {
    conn.prepare_cached("DELETE FROM sync_covers WHERE owner = ?1")?.execute(params![owner])?;
    Ok(())
}

/// The server would not take the picture `hash`: it stays on this computer alone, and nothing the server says clears it.
pub(crate) fn keep_local(conn: &Connection, hash: &str) -> Result<()> {
    conn.execute("DELETE FROM sync_covers WHERE blob = ?1", params![hash])?;
    Ok(())
}

/// The picture `hash` as an album or a playlist here holds it now.
pub(crate) fn bytes_of(conn: &Connection, hash: &str) -> Result<Option<Vec<u8>>> {
    let mut stmt = conn.prepare_cached("SELECT owner, names_json FROM sync_covers WHERE blob = ?1")?;
    let owners: Vec<(String, String)> = stmt
        .query_map(params![hash], |row| Ok((row.get(0)?, row.get(1)?)))?
        .collect::<std::result::Result<_, _>>()?;
    for (owner, names) in owners {
        let bytes = match owner.strip_prefix("playlist:") {
            Some(id) => playlist_picture(conn, id)?,
            None => match serde_json::from_str::<Vec<CoverName>>(&names)?.first() {
                Some(name) => chosen_picture(conn, name)?,
                None => None,
            },
        };
        if let Some(bytes) = bytes.filter(|bytes| hash_of(bytes) == hash) {
            return Ok(Some(bytes));
        }
    }
    Ok(None)
}

fn playlist_picture(conn: &Connection, sync_id: &str) -> Result<Option<Vec<u8>>> {
    Ok(conn
        .prepare_cached("SELECT customCoverData FROM playlists WHERE syncId = ?1")?
        .query_row(params![sync_id], |row| row.get::<_, Option<Vec<u8>>>(0))
        .optional()?
        .flatten())
}

fn chosen_picture(conn: &Connection, (title, artist): &CoverName) -> Result<Option<Vec<u8>>> {
    Ok(conn
        .prepare_cached("SELECT customCoverData FROM albumInfo WHERE title = ?1 AND artist = ?2")?
        .query_row(params![title, artist], |row| row.get::<_, Option<Vec<u8>>>(0))
        .optional()?
        .flatten())
}

/// The mutation that puts `bytes` on the server as the cover of the album `names` begins with, noting that this computer holds it.
fn album_mutation(conn: &Connection, names: &[CoverName], bytes: &[u8]) -> Result<Option<NewMutation>> {
    let hash = hash_of(bytes);
    let Some(document) = AlbumCoverDocument::new(names, &hash) else {
        return Ok(None);
    };
    let key = AlbumCoverDocument::scalar_key(&song_key_of(&document.title, &document.artist));
    let value = document.to_json();
    if validate_scalar(&key, &value).is_err() {
        return Ok(None);
    }
    let owner = scalar_key(&key);
    hold(conn, &owner, &hash, names)?;
    Ok(Some(NewMutation::new("scalar.set", json!({ "key": key, "value": value }), vec![owner])))
}

/// The person chose `bytes` for the album shown as `names[0]`, whose songs carry the other names.
pub(crate) fn record_album(conn: &Connection, names: &[CoverName], bytes: &[u8]) -> Result<()> {
    if !fits(bytes) || !records_albums(conn)? {
        return Ok(());
    }
    if let Some(mutation) = album_mutation(conn, names, bytes)? {
        pending::append(conn, mutation)?;
    }
    Ok(())
}

/// The person went back to the original artwork of the album shown as `names[0]`.
pub(crate) fn record_album_cleared(conn: &Connection, names: &[CoverName]) -> Result<()> {
    let Some((title, artist)) = names.first().filter(|_| records_albums(conn).unwrap_or(false)) else {
        return Ok(());
    };
    let key = AlbumCoverDocument::scalar_key(&song_key_of(title, artist));
    let owner = scalar_key(&key);
    let_go(conn, &owner)?;
    pending::append(conn, NewMutation::new("scalar.clear", json!({ "key": key }), vec![owner]))?;
    Ok(())
}

/// The person chose `bytes` for a playlist.
pub(crate) fn record_playlist(conn: &Connection, sync_id: &str, bytes: &[u8]) -> Result<()> {
    if !fits(bytes) {
        return Ok(());
    }
    let hash = hash_of(bytes);
    let owner = playlist_key(sync_id);
    hold(conn, &owner, &hash, &[])?;
    pending::append(
        conn,
        NewMutation::new("playlist.setCover", json!({ "id": sync_id, "blob": hash }), vec![owner]),
    )?;
    Ok(())
}

/// The person went back to a playlist's automatic cover.
pub(crate) fn record_playlist_cleared(conn: &Connection, sync_id: &str) -> Result<()> {
    let owner = playlist_key(sync_id);
    let_go(conn, &owner)?;
    pending::append(
        conn,
        NewMutation::new("playlist.clearCover", json!({ "id": sync_id }), vec![owner]),
    )?;
    Ok(())
}

/// Offers the covers chosen before the server could keep them, once per link and
/// after the first pull, so a cover another device already put there wins.
pub(crate) fn import(conn: &Connection, floor: Stamp) -> Result<()> {
    if meta::get(conn, meta::PLAYLIST_COVERS_IMPORTED)?.is_none() {
        import_playlists(conn)?;
        meta::set(conn, meta::PLAYLIST_COVERS_IMPORTED, "1")?;
    }
    if meta::get(conn, meta::ALBUM_COVERS)?.is_some() && meta::get(conn, meta::ALBUM_COVERS_IMPORTED)?.is_none() {
        import_albums(conn, floor)?;
        meta::set(conn, meta::ALBUM_COVERS_IMPORTED, "1")?;
    }
    Ok(())
}

/// A playlist's creation stamps its cover too, so an offer stamped any earlier
/// would lose to an empty cover nobody chose. It is stamped now instead, and only
/// where no device has chosen or removed a cover.
fn import_playlists(conn: &Connection) -> Result<()> {
    let ids: Vec<String> = {
        let mut stmt = conn.prepare("SELECT syncId FROM playlists WHERE syncId IS NOT NULL AND customCoverData IS NOT NULL ORDER BY id")?;
        let rows = stmt.query_map([], |row| row.get(0))?;
        rows.collect::<std::result::Result<_, _>>()?
    };
    for id in ids {
        if held(conn, &playlist_key(&id))?.is_some() || !cover_is_untouched(super::base::playlist(conn, &id)?.as_ref()) {
            continue;
        }
        if let Some(bytes) = playlist_picture(conn, &id)? {
            record_playlist(conn, &id, &bytes)?;
        }
    }
    Ok(())
}

fn cover_is_untouched(playlist: Option<&Playlist>) -> bool {
    playlist.is_none_or(|playlist| {
        playlist.cover_blob.is_none() && playlist.stamps.cover.wall_ms() / 1000 <= playlist.created_at
    })
}

fn import_albums(conn: &Connection, floor: Stamp) -> Result<()> {
    for names in chosen_albums(conn)? {
        let key = AlbumCoverDocument::scalar_key(&song_key_of(&names[0].0, &names[0].1));
        if super::base::scalar(conn, &key)?.is_some() || held(conn, &scalar_key(&key))?.is_some() {
            continue;
        }
        let Some(bytes) = chosen_picture(conn, &names[0])?.filter(|bytes| fits(bytes)) else {
            continue;
        };
        if let Some(mutation) = album_mutation(conn, &names, &bytes)? {
            pending::append(conn, mutation.stamped(floor))?;
        }
    }
    Ok(())
}

/// The albums with a chosen cover, each as the names its picture is stored
/// under with the one its page most likely shows first: the credit most of its
/// songs carry, then a name no song performs under, then the busiest performer.
fn chosen_albums(conn: &Connection) -> Result<Vec<Vec<CoverName>>> {
    let mut stmt = conn.prepare(
        "SELECT title, artist, customCoverData FROM albumInfo WHERE customCoverData IS NOT NULL ORDER BY id",
    )?;
    let rows = stmt.query_map([], |row| {
        Ok(((row.get::<_, String>(0)?, row.get::<_, String>(1)?), hash_of(&row.get::<_, Vec<u8>>(2)?)))
    })?;
    let mut pictures: BTreeMap<(String, String), Vec<CoverName>> = BTreeMap::new();
    for row in rows {
        let (name, hash) = row?;
        let release = crate::hygiene::consolidation_base_title(&crate::keys::release_title(&name.0));
        pictures.entry((release, hash)).or_default().push(name);
    }
    let mut albums = Vec::new();
    for names in pictures.into_values() {
        for mut album in by_credit(conn, names)? {
            let shown = shown_name(conn, &album)?;
            album.retain(|name| *name != shown);
            album.insert(0, shown);
            albums.push(album);
        }
    }
    Ok(albums)
}

/// Splits names that share a title and a picture by the artist they belong to, so one picture chosen for two artists' albums of a name stays two covers.
fn by_credit(conn: &Connection, names: Vec<CoverName>) -> Result<Vec<Vec<CoverName>>> {
    let mut albums: BTreeMap<String, Vec<CoverName>> = BTreeMap::new();
    for name in names {
        let credit = credit_of(conn, &name)?.unwrap_or_else(|| name.1.clone());
        albums.entry(artist_key(&credit)).or_default().push(name);
    }
    Ok(albums.into_values().collect())
}

fn credit_of(conn: &Connection, (title, artist): &CoverName) -> Result<Option<String>> {
    Ok(conn
        .prepare_cached(
            "SELECT albumArtist FROM tracks WHERE albumTitle = ?1 AND artist = ?2 AND COALESCE(albumArtist, '') <> ''
             GROUP BY albumArtist ORDER BY COUNT(*) DESC, albumArtist LIMIT 1",
        )?
        .query_row(params![title, artist], |row| row.get(0))
        .optional()?)
}

fn shown_name(conn: &Connection, names: &[CoverName]) -> Result<CoverName> {
    let mut credits = BTreeSet::new();
    let mut best: Option<((bool, bool, i64), &CoverName)> = None;
    for name in names {
        credits.extend(credit_of(conn, name)?);
    }
    for name in names {
        let songs: i64 = conn
            .prepare_cached("SELECT COUNT(*) FROM tracks WHERE albumTitle = ?1 AND artist = ?2")?
            .query_row(params![name.0, name.1], |row| row.get(0))?;
        let rank = (credits.contains(&name.1), songs == 0, songs);
        if best.as_ref().is_none_or(|(held, _)| rank > *held) {
            best = Some((rank, name));
        }
    }
    Ok(best.map(|(_, name)| name.clone()).unwrap_or_default())
}

/// The names the album's songs carry here, the one its page shows first. Empty when the library holds none of its songs.
fn names_here(conn: &Connection, document: &AlbumCoverDocument) -> Result<Vec<CoverName>> {
    let mut titles: Vec<&str> = std::iter::once(document.title.as_str())
        .chain(document.names.iter().map(|(title, _)| title.as_str()))
        .collect();
    titles.sort_unstable();
    titles.dedup();
    let places = vec!["?"; titles.len()].join(", ");
    let mut stmt = conn.prepare(&format!(
        "SELECT DISTINCT albumTitle, artist, albumArtist FROM tracks WHERE albumTitle IN ({places})"
    ))?;
    let rows = stmt.query_map(params_from_iter(&titles), |row| {
        Ok(((row.get::<_, String>(0)?, row.get::<_, String>(1)?), row.get::<_, Option<String>>(2)?))
    })?;
    let act = artist_key(&document.artist);
    let shown = (document.title.clone(), document.artist.clone());
    let mut names = BTreeSet::new();
    for row in rows {
        let (name, credit) = row?;
        let belongs = name == shown
            || document.names.contains(&name)
            || artist_key(&name.1) == act
            || credit.is_some_and(|credit| artist_key(&credit) == act);
        if belongs {
            names.insert(name);
        }
    }
    if names.is_empty() {
        return Ok(Vec::new());
    }
    names.remove(&shown);
    Ok(std::iter::once(shown).chain(names).collect())
}

fn write_picture(conn: &Connection, names: &[CoverName], bytes: &[u8], only_missing: bool) -> Result<Vec<CoverName>> {
    let keep = if only_missing { "WHERE albumInfo.customCoverData IS NULL" } else { "" };
    let mut stmt = conn.prepare_cached(&format!(
        "INSERT INTO albumInfo (title, artist, customCoverData) VALUES (?1, ?2, ?3)
         ON CONFLICT(title, artist) DO UPDATE SET customCoverData = excluded.customCoverData {keep}"
    ))?;
    let mut written = Vec::new();
    for name in names {
        if stmt.execute(params![name.0, name.1, bytes])? > 0 {
            written.push(name.clone());
        }
    }
    Ok(written)
}

/// Brings an album's cover in line with what the server now says. A picture not
/// held yet is left to [`missing`]; one already held only reaches songs that
/// arrived since. Answers the names whose cover changed.
pub(crate) fn settle_album(conn: &Connection, key: &str, visible: Option<&Scalar>) -> Result<Vec<CoverName>> {
    let owner = scalar_key(key);
    let Some(held) = held(conn, &owner)? else {
        return Ok(Vec::new());
    };
    let Some(scalar) = visible else {
        return Ok(Vec::new());
    };
    if scalar.deleted {
        let_go(conn, &owner)?;
        let mut clear = conn.prepare_cached("UPDATE albumInfo SET customCoverData = NULL WHERE title = ?1 AND artist = ?2")?;
        for name in &held.names {
            clear.execute(params![name.0, name.1])?;
        }
        return Ok(held.names);
    }
    let Some(document) = AlbumCoverDocument::from_json(&scalar.value).filter(|document| document.blob.as_ref() == Some(&held.blob)) else {
        return Ok(Vec::new());
    };
    let picture = match held.names.first() {
        Some(name) => chosen_picture(conn, name)?,
        None => None,
    };
    let Some(bytes) = picture else {
        let_go(conn, &owner)?;
        return Ok(Vec::new());
    };
    let arrived: Vec<CoverName> =
        names_here(conn, &document)?.into_iter().filter(|name| !held.names.contains(name)).collect();
    if arrived.is_empty() {
        return Ok(Vec::new());
    }
    let written = write_picture(conn, &arrived, &bytes, true)?;
    let mut names = held.names;
    names.extend(written.iter().cloned());
    hold(conn, &owner, &held.blob, &names)?;
    Ok(written)
}

/// Takes a playlist's cover away when another device did. One chosen here that the server never held stays.
pub(crate) fn settle_playlist(conn: &Connection, sync_id: &str, blob: Option<&str>) -> Result<bool> {
    let owner = playlist_key(sync_id);
    if blob.is_some() || held(conn, &owner)?.is_none() {
        return Ok(false);
    }
    let_go(conn, &owner)?;
    let cleared = conn
        .prepare_cached("UPDATE playlists SET customCoverData = NULL WHERE syncId = ?1 AND customCoverData IS NOT NULL")?
        .execute(params![sync_id])?;
    Ok(cleared > 0)
}

/// The pictures the server names for albums and playlists that are here, that
/// this computer does not hold, oldest choice first. Those with a change still
/// waiting to be sent are left for the round after it.
pub(crate) fn missing(conn: &Connection) -> Result<Vec<CoverNeed>> {
    let mut needs = Vec::new();
    for (owner, hash, _) in named_playlists(conn)?.into_iter().chain(named_albums(conn)?) {
        if held(conn, &owner)?.is_none_or(|held| held.blob != hash) && !is_waiting(conn, &owner)? {
            needs.push(CoverNeed { owner, hash });
        }
    }
    Ok(needs)
}

type Named = (String, String, i64);

fn named_playlists(conn: &Connection) -> Result<Vec<Named>> {
    let mut stmt = conn.prepare_cached(
        "SELECT b.id, json_extract(b.value_json, '$.coverBlob') FROM sync_base b JOIN playlists p ON p.syncId = b.id
         WHERE b.kind = 'playlist' AND b.deleted = 0 AND json_extract(b.value_json, '$.coverBlob') IS NOT NULL",
    )?;
    let rows = stmt.query_map([], |row| Ok((playlist_key(&row.get::<_, String>(0)?), row.get(1)?, 0)))?;
    Ok(rows.collect::<std::result::Result<_, _>>()?)
}

fn named_albums(conn: &Connection) -> Result<Vec<Named>> {
    let mut stmt = conn.prepare_cached(
        "SELECT b.value_json FROM sync_base b
         LEFT JOIN sync_covers c ON c.owner = 'scalar:' || b.id
         WHERE b.kind = 'scalar' AND b.id >= ?1 AND b.id < ?2 AND b.deleted = 0
           AND json_extract(b.value_json, '$.value.blob') IS NOT NULL
           AND json_extract(b.value_json, '$.value.blob') IS NOT c.blob",
    )?;
    let end = format!("{}0", ALBUM_COVER_PREFIX.trim_end_matches('/'));
    let rows = stmt.query_map(params![ALBUM_COVER_PREFIX, end], |row| row.get::<_, String>(0))?;
    let mut named = Vec::new();
    for text in rows {
        let scalar: Scalar = serde_json::from_str(&text?)?;
        let Some(document) = AlbumCoverDocument::from_json(&scalar.value) else {
            continue;
        };
        let Some(hash) = document.blob.clone() else {
            continue;
        };
        if !names_here(conn, &document)?.is_empty() {
            named.push((scalar_key(&scalar.key), hash, scalar.stamp.0));
        }
    }
    named.sort_by_key(|(_, _, stamp)| *stamp);
    Ok(named)
}

fn is_waiting(conn: &Connection, owner: &str) -> Result<bool> {
    let mut stmt = conn.prepare_cached("SELECT touches_json FROM sync_pending WHERE failed = 0 AND name <> 'listen.record'")?;
    let mut rows = stmt.query([])?;
    while let Some(row) = rows.next()? {
        if serde_json::from_str::<Vec<String>>(&row.get::<_, String>(0)?)?.iter().any(|key| key == owner) {
            return Ok(true);
        }
    }
    Ok(false)
}

/// Stores a fetched picture for the album or playlist that names it, unless it
/// is not the picture asked for or the choice changed meanwhile. Answers the
/// album names whose cover changed, and whether a playlist's did.
pub(crate) fn apply(conn: &Connection, need: &CoverNeed, bytes: &[u8]) -> Result<Applied> {
    if hash_of(bytes) != need.hash || is_waiting(conn, &need.owner)? {
        return Ok(Applied::Nothing);
    }
    if let Some(id) = need.owner.strip_prefix("playlist:") {
        if super::base::playlist(conn, id)?.and_then(|playlist| playlist.cover_blob).as_ref() != Some(&need.hash) {
            return Ok(Applied::Nothing);
        }
        conn.execute("UPDATE playlists SET customCoverData = ?1 WHERE syncId = ?2", params![bytes, id])?;
        hold(conn, &need.owner, &need.hash, &[])?;
        return Ok(Applied::Playlist(id.to_owned()));
    }
    let key = need.owner.strip_prefix("scalar:").unwrap_or_default();
    let Some(document) = super::base::scalar(conn, key)?
        .filter(|scalar| !scalar.deleted)
        .and_then(|scalar| AlbumCoverDocument::from_json(&scalar.value))
        .filter(|document| document.blob.as_ref() == Some(&need.hash))
    else {
        return Ok(Applied::Nothing);
    };
    let names = names_here(conn, &document)?;
    if names.is_empty() {
        return Ok(Applied::Nothing);
    }
    write_picture(conn, &names, bytes, false)?;
    hold(conn, &need.owner, &need.hash, &names)?;
    Ok(Applied::Albums(names))
}

/// What a fetched picture changed.
pub(crate) enum Applied {
    Nothing,
    Playlist(String),
    Albums(Vec<CoverName>),
}

/// The pictures that queued changes name and no push has carried yet.
pub(crate) fn unsent_hashes(conn: &Connection) -> Result<BTreeSet<String>> {
    let mut stmt = conn.prepare_cached(
        "SELECT name, args_json FROM sync_pending WHERE acked = 0 AND name IN ('playlist.setCover', 'scalar.set', 'state.reseed')",
    )?;
    let rows = stmt.query_map([], |row| Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?)))?;
    let mut hashes = BTreeSet::new();
    for row in rows {
        let (name, args) = row?;
        if name != "playlist.setCover" && !args.contains(ALBUM_COVER_PREFIX) {
            continue;
        }
        let args: Value = serde_json::from_str(&args)?;
        match name.as_str() {
            "playlist.setCover" => hashes.extend(args["blob"].as_str().map(str::to_owned)),
            "scalar.set" => hashes.extend(album_blob(&args["key"], &args["value"])),
            _ => hashes.extend(
                args["entities"].as_array().into_iter().flatten().filter_map(|entity| album_blob(&entity["id"], &entity["value"]["value"])),
            ),
        }
    }
    Ok(hashes)
}

fn album_blob(key: &Value, value: &Value) -> Option<String> {
    key.as_str().filter(|key| key.starts_with(ALBUM_COVER_PREFIX))?;
    AlbumCoverDocument::from_json(value)?.blob
}

/// Takes a picture that cannot be uploaded out of the album covers not yet sent, so no device waits for it.
pub(crate) fn strip(conn: &Connection, hash: &str) -> Result<()> {
    let queued: HashMap<i64, String> = {
        let mut stmt = conn.prepare("SELECT mutation_id, args_json FROM sync_pending WHERE acked = 0 AND name = 'scalar.set'")?;
        let rows = stmt.query_map([], |row| Ok((row.get(0)?, row.get(1)?)))?;
        rows.collect::<std::result::Result<_, _>>()?
    };
    for (id, args) in queued {
        let mut args: Value = serde_json::from_str(&args)?;
        if album_blob(&args["key"], &args["value"]).as_deref() != Some(hash) {
            continue;
        }
        args["value"]["blob"] = Value::Null;
        conn.execute(
            "UPDATE sync_pending SET args_json = ?1 WHERE mutation_id = ?2",
            params![serde_json::to_string(&args)?, id],
        )?;
    }
    Ok(())
}
