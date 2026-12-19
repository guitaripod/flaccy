//! A song as Play On names it.

use serde::{Deserialize, Serialize};

/// The sync protocol's `SongRef` without its fingerprint, which can run to kilobytes and is never needed to find a song the
/// person's other devices play.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Song {
    /// The song's identity key.
    pub song_key: String,
    /// The title.
    #[serde(default)]
    pub title: String,
    /// The artist credit.
    #[serde(default)]
    pub artist: String,
    /// The album title.
    #[serde(default)]
    pub album: String,
    /// The length in milliseconds.
    #[serde(default)]
    pub duration_ms: i64,
    /// The MusicBrainz recording id, when known.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mbid: Option<String>,
    /// The normalized album key, when known.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub album_key: Option<String>,
    /// The path inside the sender's library, when the song is a file there.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub rel_path: Option<String>,
}

impl Song {
    /// Reads a song from JSON, `None` unless it has a song key; a field of the wrong type reads as missing.
    pub fn from_value(value: &serde_json::Value) -> Option<Song> {
        let text = |key: &str| value[key].as_str().map(str::to_owned);
        let song_key = text("songKey").filter(|key| !key.is_empty())?;
        Some(Song {
            song_key,
            title: text("title").unwrap_or_default(),
            artist: text("artist").unwrap_or_default(),
            album: text("album").unwrap_or_default(),
            duration_ms: value["durationMs"].as_i64().unwrap_or(0),
            mbid: text("mbid"),
            album_key: text("albumKey"),
            rel_path: text("relPath"),
        })
    }

    /// The song as JSON.
    pub fn to_value(&self) -> serde_json::Value {
        serde_json::to_value(self).unwrap_or(serde_json::Value::Null)
    }

    /// What the song costs in a frame, counted the same way on every client so a queue is cut at the same songs: 128 for the
    /// keys, numbers and punctuation, plus each text's UTF-8 bytes, one more for each quote or backslash and five more for each
    /// control character, which JSON escapes. It is never less than the song's JSON.
    pub fn weight(&self) -> usize {
        let texts = [
            Some(self.song_key.as_str()),
            Some(self.title.as_str()),
            Some(self.artist.as_str()),
            Some(self.album.as_str()),
            self.mbid.as_deref(),
            self.album_key.as_deref(),
            self.rel_path.as_deref(),
        ];
        128 + texts.into_iter().flatten().map(text_weight).sum::<usize>()
    }
}

/// Reads a JSON array of songs, skipping entries that are not songs.
pub fn songs_from(value: &serde_json::Value) -> Vec<Song> {
    value
        .as_array()
        .map(|items| items.iter().filter_map(Song::from_value).collect())
        .unwrap_or_default()
}

/// The songs as a JSON array.
pub fn songs_value(songs: &[Song]) -> serde_json::Value {
    serde_json::Value::Array(songs.iter().map(Song::to_value).collect())
}

/// A text's cost in a frame: its UTF-8 bytes, one more for each quote or backslash, five more for each control character.
pub fn text_weight(text: &str) -> usize {
    text.len()
        + text
            .chars()
            .map(|character| match character {
                '"' | '\\' => 1,
                character if (character as u32) < 0x20 => 5,
                _ => 0,
            })
            .sum::<usize>()
}
