//! Flaccy's library layer without a UI: the SQLite database, the folder
//! scanner, track versions, fingerprints, hygiene and recap logic, and the
//! text keys they share. It builds with no GTK or GStreamer packages so a
//! headless server can reuse it.

pub mod album_lookup;
pub mod artist_listening;
pub mod artist_names;
pub mod artist_profile;
pub mod catalog_match;
pub mod cover_search;
pub mod db;
pub mod discover;
pub mod disk_cache;
pub mod embedded_picture;
pub mod fingerprint;
pub mod folder_covers;
pub mod folder_watch;
pub mod hygiene;
mod id3_frames;
pub mod keys;
pub mod library;
pub mod library_debut;
pub mod listen_history;
pub mod logger;
pub mod lrclib;
pub mod medium;
pub mod music_video;
pub mod os;
pub mod pacing;
pub mod play_on;
pub mod playlist_import;
pub mod playlist_matcher;
pub mod recap;
pub mod remote;
pub mod scanner;
pub mod server_sync;
pub mod song_details;
pub mod song_listening;
pub mod song_work;
pub mod sound_analysis;
pub mod sound_tags;
pub mod tag_write;
#[cfg(feature = "music-videos")]
pub mod tools;
pub mod versions;

pub(crate) use flaccy_shared::load_progress;
