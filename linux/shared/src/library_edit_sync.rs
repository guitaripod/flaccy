//! Get Info edits, album details and smart playlists as Flaccy Server carries
//! them, so a change made on one device reaches every linked one.
//!
//! - `meta/<song key>`: a song's hand-set details, keyed by the title and
//!   artist in the song's own tags, so every library holding the song finds it
//!   whatever it was renamed to. Only the fields the person set are present; a
//!   cleared scalar means the song was reverted.
//! - `pref/album/<key>`: an album's year and genre, keyed by the song key of
//!   the album's title and artist as the album page shows them; the document
//!   names the album because a key cannot be read back.
//! - `pref/cover/<key>`: the picture the person chose for an album, keyed like
//!   its year and genre. The document names the picture by the SHA-256 it is
//!   stored under on the server and lists the names the album's songs carry; a
//!   cleared scalar means the original artwork is back.
//! - `pref/smart/<sync id>`: a smart playlist's name, rules and creation time;
//!   the rules travel as their stored JSON text so a seed above `i64::MAX`
//!   survives every JSON reader. A cleared scalar means it was deleted.
//! - `pref/albumgain/<key>`: an album's own volume in tenths of a decibel, with
//!   the title and artist it was set under. A cleared scalar means 0 dB.
//! - `pref/hidden/<key>`: a song the person hid from the library, with the title,
//!   artist and album it was hidden under. A cleared scalar shows it again.
//!
//! Every Flaccy Server release accepts all six, but only one that lists
//! `album.covers` in `/hello` keeps the pictures. Mirrors
//! `Core/FlaccyCore/Sources/FlaccyCore/ServerSync/LibraryEditDocuments.swift`;
//! the tests assert the same cases.

use crate::equalizer::song_gain;
use crate::smart_playlist::SmartPlaylistRules;
use crate::track_info::{cleaned_text, Edit, Field, Values, MAX_NUMBER};
use serde_json::{json, Map, Value};

pub const SONG_EDIT_PREFIX: &str = "meta/";
pub const ALBUM_DETAILS_PREFIX: &str = "pref/album/";
pub const ALBUM_COVER_PREFIX: &str = "pref/cover/";
pub const ALBUM_GAIN_PREFIX: &str = "pref/albumgain/";
pub const HIDDEN_SONG_PREFIX: &str = "pref/hidden/";
pub const SMART_PLAYLIST_PREFIX: &str = "pref/smart/";

/// How many bytes of names a cover document lists, which keeps it well under
/// the 4 KiB a server takes for a `pref/` value.
const COVER_NAMES_BUDGET: usize = 2_400;

/// A song's Get Info edit as Flaccy Server carries it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SongEditDocument {
    pub fields: Field,
    pub values: Values,
}

impl SongEditDocument {
    /// Keeps only the values of `fields`, so two documents that set the same
    /// fields to the same values are equal.
    pub fn new(fields: Field, values: &Values) -> Self {
        let fields = fields.intersection(Field::ALL);
        Self {
            fields,
            values: Values {
                title: if fields.contains(Field::TITLE) { values.title.clone() } else { String::new() },
                artist: if fields.contains(Field::ARTIST) { values.artist.clone() } else { String::new() },
                album_title: if fields.contains(Field::ALBUM_TITLE) { values.album_title.clone() } else { String::new() },
                album_artist: if fields.contains(Field::ALBUM_ARTIST) { values.album_artist.clone() } else { None },
                track_number: if fields.contains(Field::TRACK_NUMBER) { values.track_number } else { 0 },
                disc_number: if fields.contains(Field::DISC_NUMBER) { values.disc_number } else { None },
            },
        }
    }

    pub fn scalar_key(song_key: &str) -> String {
        format!("{SONG_EDIT_PREFIX}{song_key}")
    }

    /// The edit this document asks for.
    pub fn edit(&self) -> Edit {
        Edit {
            fields: self.fields,
            values: self.values.clone(),
        }
    }

    pub fn to_json(&self) -> Value {
        let mut object = Map::new();
        object.insert("v".into(), json!(1));
        let fields = self.fields;
        let values = &self.values;
        if fields.contains(Field::TITLE) {
            object.insert("title".into(), json!(values.title));
        }
        if fields.contains(Field::ARTIST) {
            object.insert("artist".into(), json!(values.artist));
        }
        if fields.contains(Field::ALBUM_TITLE) {
            object.insert("album".into(), json!(values.album_title));
        }
        if fields.contains(Field::ALBUM_ARTIST) {
            object.insert("albumArtist".into(), json!(values.album_artist));
        }
        if fields.contains(Field::TRACK_NUMBER) {
            object.insert("track".into(), json!(values.track_number));
        }
        if fields.contains(Field::DISC_NUMBER) {
            object.insert("disc".into(), json!(values.disc_number));
        }
        Value::Object(object)
    }

    /// Reads a document, keeping only values that pass the same rules a typed
    /// edit does; `None` for anything else, and for a document that sets nothing.
    pub fn from_json(value: &Value) -> Option<Self> {
        let object = value.as_object()?;
        let mut fields = Field::NONE;
        let mut values = Values::default();
        if let Some(title) = text(object.get("title")) {
            fields.insert(Field::TITLE);
            values.title = title;
        }
        if let Some(artist) = text(object.get("artist")) {
            fields.insert(Field::ARTIST);
            values.artist = artist;
        }
        if let Some(album) = text(object.get("album")) {
            fields.insert(Field::ALBUM_TITLE);
            values.album_title = album;
        }
        match object.get("albumArtist") {
            Some(Value::Null) => fields.insert(Field::ALBUM_ARTIST),
            Some(credit) => {
                if let Some(credit) = text(Some(credit)) {
                    fields.insert(Field::ALBUM_ARTIST);
                    values.album_artist = Some(credit);
                }
            }
            None => {}
        }
        if let Some(track) = number(object.get("track")) {
            fields.insert(Field::TRACK_NUMBER);
            values.track_number = track;
        }
        match object.get("disc") {
            Some(Value::Null) => fields.insert(Field::DISC_NUMBER),
            Some(disc) => {
                if let Some(disc) = number(Some(disc)) {
                    fields.insert(Field::DISC_NUMBER);
                    values.disc_number = Some(disc);
                }
            }
            None => {}
        }
        if fields.is_empty() {
            return None;
        }
        Some(Self::new(fields, &values))
    }
}

/// An album's year and genre as the person set them. An empty text is a detail
/// they cleared, `None` one that the device behind the document does not know.
/// Until Flaccy 2.4.1 a cleared detail was written as `None` too.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AlbumDetailsDocument {
    pub title: String,
    pub artist: String,
    pub year: Option<String>,
    pub genre: Option<String>,
}

impl AlbumDetailsDocument {
    pub fn scalar_key(album_key: &str) -> String {
        format!("{ALBUM_DETAILS_PREFIX}{album_key}")
    }

    pub fn to_json(&self) -> Value {
        json!({
            "v": 1,
            "title": self.title,
            "artist": self.artist,
            "year": self.year,
            "genre": self.genre,
        })
    }

    pub fn from_json(value: &Value) -> Option<Self> {
        let title = value.get("title")?.as_str().filter(|title| !title.is_empty())?;
        let artist = value.get("artist")?.as_str()?;
        let detail = |key: &str| value.get(key).and_then(Value::as_str).map(cleaned_text);
        Some(Self {
            title: title.to_owned(),
            artist: artist.to_owned(),
            year: detail("year"),
            genre: detail("genre"),
        })
    }
}

/// An album's own volume as Flaccy Server carries it. The document names the
/// album, because a key cannot be read back.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AlbumGainDocument {
    pub title: String,
    pub artist: String,
    pub tenths: i32,
}

impl AlbumGainDocument {
    pub fn scalar_key(album_key: &str) -> String {
        format!("{ALBUM_GAIN_PREFIX}{album_key}")
    }

    pub fn to_json(&self) -> Value {
        json!({ "v": 1, "title": self.title, "artist": self.artist, "tenths": self.tenths })
    }

    pub fn from_json(value: &Value) -> Option<Self> {
        Some(Self {
            title: value.get("title")?.as_str().filter(|title| !title.is_empty())?.to_owned(),
            artist: value.get("artist")?.as_str()?.to_owned(),
            tenths: song_gain::from_server(value.get("tenths")?.as_i64()?),
        })
    }
}

/// A song the person hid, as Flaccy Server carries it. The document names the
/// song, because a key cannot be read back and the list of hidden songs shows
/// it on devices that do not hold its file.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HiddenSongDocument {
    pub title: String,
    pub artist: String,
    pub album: String,
}

impl HiddenSongDocument {
    pub fn scalar_key(song_key: &str) -> String {
        format!("{HIDDEN_SONG_PREFIX}{song_key}")
    }

    pub fn to_json(&self) -> Value {
        json!({ "v": 1, "title": self.title, "artist": self.artist, "album": self.album })
    }

    pub fn from_json(value: &Value) -> Option<Self> {
        Some(Self {
            title: value.get("title")?.as_str().filter(|title| !title.is_empty())?.to_owned(),
            artist: value.get("artist")?.as_str()?.to_owned(),
            album: value.get("album")?.as_str()?.to_owned(),
        })
    }
}

/// The picture the person chose for an album, as Flaccy Server carries it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AlbumCoverDocument {
    pub title: String,
    pub artist: String,
    /// The album title and performer pairs the album's songs carry, as many as fit.
    pub names: Vec<(String, String)>,
    /// The SHA-256 of the picture, or `None` when the device could not upload it.
    pub blob: Option<String>,
}

impl AlbumCoverDocument {
    /// `names` begins with the title and artist the album page shows. `None`
    /// when there is no name to file the picture under.
    pub fn new(names: &[(String, String)], blob: &str) -> Option<Self> {
        let (title, artist) = names.first().filter(|(title, _)| !title.is_empty())?;
        let mut room = COVER_NAMES_BUDGET;
        let listed = names[1..]
            .iter()
            .take_while(|(title, artist)| {
                let size = title.len() + artist.len() + 6;
                let fits = size <= room;
                room = room.saturating_sub(size);
                fits
            })
            .cloned()
            .collect();
        Some(Self {
            title: title.clone(),
            artist: artist.clone(),
            names: listed,
            blob: Some(blob.to_owned()),
        })
    }

    pub fn scalar_key(album_key: &str) -> String {
        format!("{ALBUM_COVER_PREFIX}{album_key}")
    }

    pub fn to_json(&self) -> Value {
        json!({
            "v": 1,
            "title": self.title,
            "artist": self.artist,
            "names": self.names.iter().map(|(title, artist)| json!([title, artist])).collect::<Vec<_>>(),
            "blob": self.blob,
        })
    }

    pub fn from_json(value: &Value) -> Option<Self> {
        let title = value.get("title")?.as_str().filter(|title| !title.is_empty())?;
        let artist = value.get("artist")?.as_str()?;
        let names = value.get("names").and_then(Value::as_array).into_iter().flatten().filter_map(|pair| {
            let title = pair.get(0)?.as_str().filter(|title| !title.is_empty())?;
            Some((title.to_owned(), pair.get(1)?.as_str()?.to_owned()))
        });
        Some(Self {
            title: title.to_owned(),
            artist: artist.to_owned(),
            names: names.collect(),
            blob: value.get("blob").and_then(Value::as_str).filter(|blob| is_blob_hash(blob)).map(str::to_owned),
        })
    }
}

/// True for the 64 lowercase hex characters a stored picture is named by.
fn is_blob_hash(text: &str) -> bool {
    text.len() == 64 && text.bytes().all(|byte| matches!(byte, b'0'..=b'9' | b'a'..=b'f'))
}

/// A smart playlist as Flaccy Server carries it.
#[derive(Clone, Debug, PartialEq)]
pub struct SmartPlaylistDocument {
    pub name: String,
    pub rules: SmartPlaylistRules,
    pub created_at_ms: i64,
}

impl SmartPlaylistDocument {
    pub fn scalar_key(sync_id: &str) -> String {
        format!("{SMART_PLAYLIST_PREFIX}{sync_id}")
    }

    pub fn to_json(&self) -> Value {
        json!({
            "v": 1,
            "name": self.name,
            "rules": self.rules.encoded(),
            "createdAt": self.created_at_ms,
        })
    }

    pub fn from_json(value: &Value) -> Option<Self> {
        let name = cleaned_text(value.get("name")?.as_str()?);
        if name.is_empty() {
            return None;
        }
        let rules = SmartPlaylistRules::decoded(value.get("rules")?.as_str()?)?;
        Some(Self {
            name,
            rules,
            created_at_ms: value.get("createdAt").and_then(Value::as_i64).unwrap_or(0),
        })
    }
}

fn text(value: Option<&Value>) -> Option<String> {
    let cleaned = cleaned_text(value?.as_str()?);
    (!cleaned.is_empty()).then_some(cleaned)
}

fn number(value: Option<&Value>) -> Option<i64> {
    value?.as_i64().filter(|number| (1..=MAX_NUMBER).contains(number))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::smart_playlist::{SmartCondition, SmartField, SmartOperator};

    fn values(title: &str, track: i64) -> Values {
        Values {
            title: title.into(),
            artist: "Artist".into(),
            album_title: "Album".into(),
            album_artist: None,
            track_number: track,
            disc_number: None,
        }
    }

    #[test]
    fn a_song_edit_carries_only_the_fields_set_and_reads_back_equal() {
        let document = SongEditDocument::new(Field::TITLE.union(Field::TRACK_NUMBER), &values("Renamed", 7));
        let json = document.to_json();
        assert_eq!(json, json!({"v": 1, "title": "Renamed", "track": 7}));
        assert_eq!(SongEditDocument::from_json(&json), Some(document));
        assert_eq!(SongEditDocument::scalar_key("ab"), "meta/ab");
    }

    #[test]
    fn a_cleared_credit_and_disc_are_kept_as_set_to_nothing() {
        let document = SongEditDocument::from_json(&json!({"albumArtist": null, "disc": null})).unwrap();
        assert_eq!(document.fields, Field::ALBUM_ARTIST.union(Field::DISC_NUMBER));
        assert_eq!(document.values.album_artist, None);
        assert_eq!(document.values.disc_number, None);
    }

    #[test]
    fn values_outside_the_rules_are_dropped_and_an_empty_document_is_nothing() {
        let document = SongEditDocument::from_json(&json!({"title": "  Two   words ", "track": 1000, "disc": 0})).unwrap();
        assert_eq!(document.fields, Field::TITLE);
        assert_eq!(document.values.title, "Two words");
        assert_eq!(SongEditDocument::from_json(&json!({"title": "   "})), None);
        assert_eq!(SongEditDocument::from_json(&json!("text")), None);
    }

    #[test]
    fn album_details_name_their_album_and_carry_a_cleared_detail() {
        let document = AlbumDetailsDocument {
            title: "Album".into(),
            artist: "Artist".into(),
            year: Some("1999".into()),
            genre: None,
        };
        let json = document.to_json();
        assert_eq!(json["genre"], Value::Null);
        assert_eq!(AlbumDetailsDocument::from_json(&json), Some(document.clone()));
        let cleared = AlbumDetailsDocument { genre: Some(String::new()), ..document };
        assert_eq!(cleared.to_json()["genre"], "");
        assert_eq!(AlbumDetailsDocument::from_json(&cleared.to_json()), Some(cleared));
        assert_eq!(AlbumDetailsDocument::from_json(&json!({"artist": "A"})), None);
    }

    #[test]
    fn an_album_cover_names_its_picture_and_the_songs_it_covers() {
        let blob = "ab".repeat(32);
        let names = [("Album", "Artist"), ("Album", "Artist feat. Guest"), ("Album (Disc 2)", "Artist")]
            .map(|(title, artist)| (title.to_owned(), artist.to_owned()));
        let document = AlbumCoverDocument::new(&names, &blob).unwrap();
        let json = document.to_json();
        assert_eq!(
            json,
            json!({"v": 1, "title": "Album", "artist": "Artist", "blob": blob,
                   "names": [["Album", "Artist feat. Guest"], ["Album (Disc 2)", "Artist"]]})
        );
        assert_eq!(AlbumCoverDocument::from_json(&json), Some(document));
        assert_eq!(AlbumCoverDocument::scalar_key("ab"), "pref/cover/ab");
        assert_eq!(AlbumCoverDocument::new(&[], &blob), None);
        assert_eq!(AlbumCoverDocument::new(&[(String::new(), "Artist".into())], &blob), None);
    }

    #[test]
    fn an_album_cover_without_a_usable_picture_names_none() {
        for blob in [json!(null), json!("../secret"), json!("AB".repeat(32)), json!(7)] {
            let document = AlbumCoverDocument::from_json(&json!({"title": "A", "artist": "B", "blob": blob})).unwrap();
            assert_eq!((document.blob, document.names), (None, Vec::new()));
        }
        assert_eq!(AlbumCoverDocument::from_json(&json!({"title": "", "artist": "B"})), None);
    }

    #[test]
    fn a_compilation_of_many_performers_stays_under_the_servers_limit() {
        let names: Vec<(String, String)> =
            (0..500).map(|n| ("A \"Quoted\" Compilation".to_owned(), format!("Performer \"{n}\""))).collect();
        let document = AlbumCoverDocument::new(&names, &"0".repeat(64)).unwrap();
        assert!(document.names.len() > 40);
        assert!(document.to_json().to_string().len() < 4_096);
    }

    #[test]
    fn smart_rules_travel_as_text_so_a_full_range_seed_survives() {
        let rules = SmartPlaylistRules {
            conditions: vec![SmartCondition::new(SmartField::Loved, SmartOperator::IsTrue)],
            seed: u64::MAX - 1,
            ..Default::default()
        };
        let document = SmartPlaylistDocument {
            name: "Loved".into(),
            rules,
            created_at_ms: 1_700_000_000_000,
        };
        let json = document.to_json();
        assert!(json["rules"].is_string());
        let text = serde_json::to_string(&json).unwrap();
        let reread: Value = serde_json::from_str(&text).unwrap();
        assert_eq!(SmartPlaylistDocument::from_json(&reread), Some(document));
        assert_eq!(SmartPlaylistDocument::from_json(&json!({"name": "x", "rules": "{"})), None);
    }

    #[test]
    fn an_albums_volume_names_its_album_and_is_held_inside_the_controls_range() {
        let document = AlbumGainDocument { title: "Album".into(), artist: "Artist".into(), tenths: -35 };
        assert_eq!(document.to_json(), json!({ "v": 1, "title": "Album", "artist": "Artist", "tenths": -35 }));
        assert_eq!(AlbumGainDocument::from_json(&document.to_json()), Some(document));
        assert_eq!(AlbumGainDocument::scalar_key("ab"), "pref/albumgain/ab");
        let wide = json!({ "title": "Album", "artist": "", "tenths": 240 });
        assert_eq!(AlbumGainDocument::from_json(&wide).map(|document| document.tenths), Some(120));
        for broken in [json!({ "title": "", "artist": "A", "tenths": 5 }), json!({ "title": "T", "artist": "A", "tenths": 3.5 })] {
            assert_eq!(AlbumGainDocument::from_json(&broken), None);
        }
    }

    #[test]
    fn a_hidden_song_names_itself() {
        let document = HiddenSongDocument { title: "Intro".into(), artist: "Artist".into(), album: "Album".into() };
        assert_eq!(document.to_json(), json!({ "v": 1, "title": "Intro", "artist": "Artist", "album": "Album" }));
        assert_eq!(HiddenSongDocument::from_json(&document.to_json()), Some(document));
        assert_eq!(HiddenSongDocument::scalar_key("ab"), "pref/hidden/ab");
        for broken in [json!({ "title": "", "artist": "A", "album": "B" }), json!({ "title": "T", "artist": "A" })] {
            assert_eq!(HiddenSongDocument::from_json(&broken), None);
        }
    }
}
