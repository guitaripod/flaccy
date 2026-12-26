//! The Rust half of Flaccy's cross-client logic.
//!
//! Every module here mirrors a file in `Core/FlaccyCore/Sources/FlaccyCore/Library`
//! and is covered by tests that assert the *same numbers* as the Swift cases —
//! same phase weights, same backoff ladder, same routing decisions. The crate
//! deliberately depends on nothing but `chrono`, `serde` and `serde_json` so it builds and
//! tests on any machine, including the Mac that owns the Apple clients and has
//! no GStreamer for the `flaccy` binary crate.
//!
//! Which bytes identify a file's audio and what a rescan decides about a known
//! path live in `audio_payload` and `track_revision`.

pub mod album_credit;
pub mod artist;
pub mod artwork_framing;
pub mod artwork_local;
pub mod audio_payload;
pub mod chart_share;
pub mod cover_wash;
pub mod day_order;
pub mod discover;
pub mod dominant;
pub mod dotted_line;
pub mod enrichment_job;
pub mod equalizer;
pub mod flac_tag;
pub mod folder_covers;
pub mod genres;
pub mod flow_geometry;
pub mod home;
pub mod home_copy;
pub mod id3_details;
pub mod import_failure;
pub mod import_plan;
pub mod length_copy;
pub mod library_debut;
pub mod library_edit_sync;
pub mod library_filter;
pub mod library_search;
pub mod library_surface;
pub mod listening_hour;
pub mod live_listing;
pub mod load_progress;
pub mod behind_the_song;
pub mod lyrics;
pub mod lyric_share;
pub mod meaning;
pub mod play_on;
pub mod player_stage;
pub mod playback_failure;
pub mod playlist_cover;
pub mod playlist_editing;
pub mod playlist_file;
pub mod playlist_folders;
pub mod playlist_playhead;
pub mod playlist_share;
pub mod playlist_suggestions;
pub mod precache;
pub mod reading_pace;
pub mod remote;
pub mod signal_path;
pub mod theme;
pub mod smart_playlist;
pub mod song_details;
pub mod song_listening;
pub mod song_times;
pub mod streak_calendar;
pub mod synced_settings;
pub mod system_folders;
pub mod unread_folders;
pub mod track_info;
pub mod track_page_layout;
pub mod track_revision;
