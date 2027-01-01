use serde::{Deserialize, Serialize};
use std::fs;
use std::io::Write;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::PathBuf;

#[derive(Serialize, Deserialize, Clone)]
#[serde(default)]
pub struct Config {
    pub music_dir: Option<String>,
    pub window_width: i32,
    pub window_height: i32,
    pub volume: f64,
    pub appearance: String,
    /// The color scheme of the theme that is on (`Scheme::id`). It keeps the
    /// name it had when the palettes were the only themes there were.
    pub theme: String,
    /// The theme that is on (`Pack::id`); empty means Flaccy's own.
    pub theme_pack: String,
    /// Which of the theme's variants is on; empty means its first.
    pub theme_variant: String,
    /// The person's own choices over the theme. Empty or zero means "as the
    /// theme has it": the Albums view (`AlbumsView::id`), the cover edge in
    /// pixels, the cover shape (`CoverShape::id`), `sharp`, `standard` or
    /// `round` corners, an interface font family, and the window glow `on` or
    /// `off`.
    pub albums_view: String,
    pub look_cover_size: i32,
    pub look_covers: String,
    pub look_corners: String,
    pub look_font: String,
    pub look_glow: String,
    pub autoplay_continuation: bool,
    /// Clean Library: one row per song in the Songs list and on an album's
    /// page, one play per song in stations and mixes, and an album's editions
    /// as one album.
    pub clean_library: bool,
    /// Read only to migrate a config written before Clean Library joined the
    /// two settings it replaces.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub group_album_editions: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub hide_duplicate_songs: Option<bool>,
    pub import_page_cursor: u32,
    /// The sidebar page the library shell was left on (`PAGES` names). Replaces
    /// the positional `sidebar_index`, which `load` migrates once.
    pub sidebar_page: String,
    /// Read only to migrate a config written before pages were saved by name.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub sidebar_index: Option<i32>,
    /// Which page a launch opens on: `home` or `last`.
    pub launch_page: String,
    /// Home's section order and hidden sections (`home::Layout::encoded`).
    pub home_layout: String,
    pub album_sort: String,
    pub playlist_sort: String,
    /// Whether playlists hide their Suggested Songs shelf.
    pub playlist_suggestions_hidden: bool,
    /// The Songs and Albums quick-pivot chips (`LibraryFilter::id`) and the
    /// time range the Songs "Most Played" chip counts over (`Period::api_value`).
    pub songs_filter: String,
    pub songs_range: String,
    pub albums_filter: String,
    /// The Songs table's primary sort: the column's title, lowercased, and
    /// which way it runs.
    pub songs_sort: String,
    pub songs_sort_descending: bool,
    pub np_swap_sides: bool,
    /// The last lyric clip's look (`lyric_share::Style::encode`).
    pub lyric_share_style: String,
    /// How album and playlist pages draw their songs (`TrackLayout::id`).
    pub detail_layout: String,
    /// The size the equalizer window was last left at.
    pub eq_window_width: i32,
    pub eq_window_height: i32,
    pub eq_hover_preview: bool,
    pub np_show_lyrics: bool,
    pub np_show_queue: bool,
    /// Now Playing's side panel shows Behind the Song for the song playing.
    pub np_show_notes: bool,
    /// Now Playing's side panel shows the music video's comments; Up Next and
    /// Behind the Song share the same place, so at most one of the three is on.
    pub np_show_comments: bool,
    /// Which comments come first (`musicvideo::comments::Sort::id`).
    pub np_comments_sort: String,
    /// Which side panel the library shell had open: "lyrics", "queue", "notes",
    /// or empty for none.
    pub side_panel: String,
    pub shuffle: bool,
    pub repeat_mode: String,
    pub lyrics_font_size: i32,
    /// Whole-interface zoom, 1.0 = the platform default. Lyrics scale on top of
    /// this with their own `lyrics_font_size`.
    pub ui_scale: f64,
    /// How lyrics sit on a music video (`stage_layout::LyricsStyle::id`).
    pub np_video_lyrics: String,
    /// Fetch and show each song's music video in Now Playing. Off keeps the
    /// cover and the lyrics, and no video is looked up or downloaded.
    pub music_video_auto: bool,
    pub music_video_quality: i32,
    pub music_video_llm: bool,
    /// Empty means "whichever installed Ollama model looks most suitable".
    pub music_video_llm_model: String,
    pub music_video_align: bool,
    /// Fetch lyrics for every song in the library in the background, not only
    /// the queue and what is played. On unless the person turned it off.
    pub lyrics_whole_library: bool,
    /// The floating lyrics: whether they open by themselves when Flaccy is
    /// left, leave clicks to what is behind them, how solid their ground is
    /// (0 to 1) and where they were left (`window::Place`).
    pub floating_lyrics_when_away: bool,
    pub floating_lyrics_click_through: bool,
    pub floating_lyrics_ground: f64,
    pub floating_lyrics_place: String,
    /// Sound Check: every song played at the same loudness. Off until the person turns it on.
    pub sound_check: bool,
    /// The OpenAI-compatible model server that explains lyrics; empty means
    /// `OLLAMA_HOST`, else Ollama on this computer.
    pub meaning_server: String,
    /// The model that explains lyrics; empty means one the server already has
    /// loaded, else the first instruct model it recognises.
    pub meaning_model: String,
    /// Prepare the music videos of the songs coming up ahead of time.
    pub precache_video: bool,
    /// How much disk prepared music videos may use, in gigabytes.
    pub precache_video_cap_gb: u32,
    /// How much disk the remote songs' cache may use before the least recently
    /// played go, in gigabytes. Kept downloads sit outside it.
    pub remote_cache_cap_gb: u32,
    /// The form songs downloaded from a server are kept in: `original`,
    /// `aac256` or `aac128`; empty or unknown means AAC at 256 kbps.
    pub remote_download_quality: String,
    /// Which source the Songs page is narrowed to: empty for all of them,
    /// `local` for the music folder, or a server id.
    pub songs_source: String,
    /// What the connected Flaccy Server calls itself; empty when none is connected.
    pub flaccy_server_name: String,
    /// The person closed the Servers footer about Flaccy Server for good.
    pub flaccy_server_nudge_dismissed: bool,
    /// The person turned off showing the connected Flaccy Server's music in the library.
    pub flaccy_server_library_hidden: bool,
    /// Whether Flaccy may enroll itself with a Flaccy Server running on this computer, without a code. A manual disconnect turns it off.
    pub flaccy_server_auto: bool,
    /// The color scheme and variant each theme was last worn with, as
    /// `scheme|variant` under the theme's id, so coming back to a theme finds
    /// it as it was left. A table, so it stays the last field: TOML writes
    /// every plain value before the first table.
    pub theme_memory: std::collections::BTreeMap<String, String>,
}

/// The cache cap a fresh install starts with, and the smallest one offered.
pub const REMOTE_CACHE_CAP_DEFAULT_GB: u32 = 2;
pub const REMOTE_CACHE_CAP_MIN_GB: u32 = 1;
pub const REMOTE_CACHE_CAP_MAX_GB: u32 = 500;

pub const PRECACHE_VIDEO_CAP_DEFAULT_GB: u32 = 10;
pub const PRECACHE_VIDEO_CAP_MIN_GB: u32 = 1;
pub const PRECACHE_VIDEO_CAP_MAX_GB: u32 = 500;

pub const DEFAULT_SIDEBAR_PAGE: &str = "albums";
pub const LAUNCH_HOME: &str = "home";
pub const LAUNCH_LAST: &str = "last";

/// The sidebar's order before Home joined it. A saved `sidebar_index` is
/// positional, so it is read against this and never against today's list.
const LEGACY_SIDEBAR_ORDER: [&str; 8] = [
    "albums",
    "songs",
    "artists",
    "playlists",
    "stats",
    "wantlist",
    "downloads",
    "guide",
];

/// The page name an old positional index stood for; out-of-range indexes land
/// on the default page.
pub fn legacy_sidebar_page(index: i32) -> &'static str {
    usize::try_from(index)
        .ok()
        .and_then(|index| LEGACY_SIDEBAR_ORDER.get(index))
        .copied()
        .unwrap_or(DEFAULT_SIDEBAR_PAGE)
}

/// Bounds for the lyrics type scale, shared by Preferences and the panel's own
/// quick controls.
pub const LYRICS_FONT_MIN: i32 = 12;
pub const LYRICS_FONT_MAX: i32 = 34;
pub const LYRICS_FONT_DEFAULT: i32 = 16;

/// Bounds and step for the interface zoom (Ctrl+= / Ctrl+- / Ctrl+0).
pub const UI_SCALE_MIN: f64 = 0.75;
pub const UI_SCALE_MAX: f64 = 2.0;
pub const UI_SCALE_STEP: f64 = 0.1;
pub const UI_SCALE_DEFAULT: f64 = 1.0;

/// Snaps a requested zoom onto the step grid inside the supported range so
/// repeated Ctrl+= / Ctrl+- never accumulate float drift.
pub fn clamp_ui_scale(scale: f64) -> f64 {
    let stepped = (scale / UI_SCALE_STEP).round() * UI_SCALE_STEP;
    (stepped * 100.0).round() / 100.0
}

impl Config {
    /// What prepared music videos may take, in bytes, kept inside the range
    /// Preferences offers.
    pub fn precache_video_cap_bytes(&self) -> u64 {
        u64::from(
            self.precache_video_cap_gb
                .clamp(PRECACHE_VIDEO_CAP_MIN_GB, PRECACHE_VIDEO_CAP_MAX_GB),
        ) * 1024
            * 1024
            * 1024
    }

    /// The form songs downloaded from a server are kept in.
    pub fn remote_download_quality(&self) -> flaccy_shared::remote::download_quality::DownloadQuality {
        flaccy_shared::remote::download_quality::DownloadQuality::from_stored_name(Some(&self.remote_download_quality))
    }

    /// The remote cache cap in bytes, kept inside the range Preferences offers.
    pub fn remote_cache_cap_bytes(&self) -> u64 {
        u64::from(
            self.remote_cache_cap_gb
                .clamp(REMOTE_CACHE_CAP_MIN_GB, REMOTE_CACHE_CAP_MAX_GB),
        ) * 1024
            * 1024
            * 1024
    }

    /// Moves a pre-Home `sidebar_index` over to `sidebar_page`, and the two
    /// settings Clean Library replaced over to it, once. Clean Library stays on
    /// only for someone who had both on.
    fn migrated(mut self) -> Config {
        if let Some(index) = self.sidebar_index.take() {
            self.sidebar_page = legacy_sidebar_page(index).to_string();
        }
        let editions = self.group_album_editions.take();
        let duplicates = self.hide_duplicate_songs.take();
        if editions.is_some() || duplicates.is_some() {
            self.clean_library = editions.unwrap_or(true) && duplicates.unwrap_or(true);
        }
        self
    }

    pub fn opens_on_home(&self) -> bool {
        self.launch_page != LAUNCH_LAST
    }

    pub fn ui_scale(&self) -> f64 {
        if self.ui_scale.is_finite() {
            clamp_ui_scale(self.ui_scale.clamp(UI_SCALE_MIN, UI_SCALE_MAX))
        } else {
            UI_SCALE_DEFAULT
        }
    }
}

impl Default for Config {
    fn default() -> Self {
        Self {
            music_dir: None,
            window_width: 1200,
            window_height: 760,
            volume: 0.9,
            appearance: "system".to_string(),
            theme: "adaptive".to_string(),
            theme_pack: String::new(),
            theme_variant: String::new(),
            albums_view: String::new(),
            look_cover_size: 0,
            look_covers: String::new(),
            look_corners: String::new(),
            look_font: String::new(),
            look_glow: String::new(),
            autoplay_continuation: true,
            clean_library: true,
            group_album_editions: None,
            hide_duplicate_songs: None,
            import_page_cursor: 1,
            sidebar_page: DEFAULT_SIDEBAR_PAGE.to_string(),
            sidebar_index: None,
            launch_page: LAUNCH_HOME.to_string(),
            home_layout: String::new(),
            album_sort: "artist".to_string(),
            playlist_sort: "name".to_string(),
            playlist_suggestions_hidden: false,
            songs_filter: "all".to_string(),
            songs_range: "1month".to_string(),
            albums_filter: "all".to_string(),
            songs_sort: "title".to_string(),
            songs_sort_descending: false,
            np_swap_sides: false,
            lyric_share_style: String::new(),
            detail_layout: "list".to_string(),
            eq_window_width: 1080,
            eq_window_height: 720,
            eq_hover_preview: true,
            np_show_lyrics: false,
            np_show_queue: false,
            np_show_notes: false,
            np_show_comments: false,
            np_comments_sort: "top".to_string(),
            side_panel: String::new(),
            shuffle: false,
            repeat_mode: "off".to_string(),
            lyrics_font_size: LYRICS_FONT_DEFAULT,
            ui_scale: UI_SCALE_DEFAULT,
            np_video_lyrics: "auto".to_string(),
            music_video_auto: true,
            music_video_quality: MUSIC_VIDEO_QUALITY_DEFAULT,
            music_video_llm: true,
            music_video_llm_model: String::new(),
            music_video_align: true,
            lyrics_whole_library: true,
            floating_lyrics_when_away: false,
            floating_lyrics_click_through: false,
            floating_lyrics_ground: 0.9,
            floating_lyrics_place: String::new(),
            sound_check: false,
            meaning_server: String::new(),
            meaning_model: String::new(),
            precache_video: true,
            precache_video_cap_gb: PRECACHE_VIDEO_CAP_DEFAULT_GB,
            remote_cache_cap_gb: REMOTE_CACHE_CAP_DEFAULT_GB,
            remote_download_quality: String::new(),
            songs_source: String::new(),
            flaccy_server_name: String::new(),
            flaccy_server_nudge_dismissed: false,
            flaccy_server_library_hidden: false,
            flaccy_server_auto: true,
            theme_memory: std::collections::BTreeMap::new(),
        }
    }
}

/// A ceiling rather than a target: 720p is where a music video still looks
/// sharp on a laptop panel without spending a phone tether's worth of data.
pub const MUSIC_VIDEO_QUALITY_DEFAULT: i32 = 720;

/// Marketing/demo mode: enabled by `--demo` or `FLACCY_DEMO=1`. Uses a separate
/// GTK application id and MPRIS bus name so a demo instance (pointed at
/// throwaway XDG dirs) can run alongside a normal instance.
pub fn demo_mode() -> bool {
    std::env::var_os("FLACCY_DEMO").is_some()
}

pub fn config_dir() -> PathBuf {
    dirs::config_dir().unwrap_or_default().join("flaccy")
}

pub fn config_path() -> PathBuf {
    config_dir().join("config.toml")
}

pub fn server_token_path() -> PathBuf {
    config_dir().join("flaccy-server-token")
}

pub fn session_path() -> PathBuf {
    config_dir().join("session")
}

pub fn load() -> Config {
    let path = config_path();
    fs::read_to_string(&path)
        .ok()
        .and_then(|text| toml::from_str::<Config>(&text).ok())
        .map(Config::migrated)
        .unwrap_or_default()
}

pub fn save(config: &Config) {
    let dir = config_dir();
    if fs::create_dir_all(&dir).is_err() {
        return;
    }
    if let Ok(text) = toml::to_string_pretty(config) {
        let _ = fs::write(config_path(), text);
    }
}

#[derive(Clone)]
pub struct Session {
    pub key: String,
    pub username: String,
}

pub fn load_session() -> Option<Session> {
    let text = fs::read_to_string(session_path()).ok()?;
    let mut lines = text.lines();
    let key = lines.next()?.trim().to_string();
    let username = lines.next().unwrap_or("").trim().to_string();
    if key.is_empty() {
        return None;
    }
    Some(Session { key, username })
}

pub fn save_session(session: &Session) {
    let dir = config_dir();
    if fs::create_dir_all(&dir).is_err() {
        return;
    }
    let result = fs::OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(0o600)
        .open(session_path())
        .and_then(|mut file| {
            file.write_all(format!("{}\n{}\n", session.key, session.username).as_bytes())?;
            file.set_permissions(fs::Permissions::from_mode(0o600))
        });
    if let Err(err) = result {
        crate::logger::error("auth", &format!("session save failed: {err}"));
    }
}

pub fn delete_session() {
    let _ = fs::remove_file(session_path());
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parse(text: &str) -> Config {
        toml::from_str::<Config>(text).unwrap().migrated()
    }

    #[test]
    fn an_old_sidebar_index_becomes_the_page_it_stood_for() {
        assert_eq!(parse("sidebar_index = 0").sidebar_page, "albums");
        assert_eq!(parse("sidebar_index = 1").sidebar_page, "songs");
        assert_eq!(parse("sidebar_index = 4").sidebar_page, "stats");
        assert_eq!(parse("sidebar_index = 6").sidebar_page, "downloads");
        assert_eq!(parse("sidebar_index = 7").sidebar_page, "guide");
    }

    #[test]
    fn clean_library_is_on_by_default_and_for_someone_who_had_both_old_settings_on() {
        assert!(parse("").clean_library);
        assert!(parse("group_album_editions = true\nhide_duplicate_songs = true").clean_library);
        assert!(parse("group_album_editions = true").clean_library);
    }

    #[test]
    fn turning_off_either_old_setting_leaves_clean_library_off_and_the_old_keys_behind() {
        assert!(!parse("group_album_editions = false\nhide_duplicate_songs = true").clean_library);
        assert!(!parse("hide_duplicate_songs = false").clean_library);
        let written = toml::to_string_pretty(&parse("hide_duplicate_songs = false")).unwrap();
        assert!(!written.contains("hide_duplicate_songs"));
        assert!(!written.contains("group_album_editions"));
        assert!(!parse(&written).clean_library);
    }

    #[test]
    fn a_stale_index_outside_the_old_list_lands_on_albums() {
        assert_eq!(parse("sidebar_index = 9").sidebar_page, "albums");
        assert_eq!(parse("sidebar_index = -1").sidebar_page, "albums");
    }

    #[test]
    fn the_migration_runs_once_and_leaves_no_index_behind() {
        let migrated = parse("sidebar_index = 3");
        assert_eq!(migrated.sidebar_index, None);
        let written = toml::to_string_pretty(&migrated).unwrap();
        assert!(!written.contains("sidebar_index"));
        assert_eq!(parse(&written).sidebar_page, "playlists");
    }

    #[test]
    fn a_saved_page_name_wins_over_nothing_and_survives_a_round_trip() {
        let config = parse("sidebar_page = \"stats\"");
        assert_eq!(config.sidebar_page, "stats");
        assert_eq!(config.launch_page, "home");
        assert!(config.opens_on_home());
    }

    #[test]
    fn where_you_left_off_is_the_only_launch_that_skips_home() {
        assert!(!parse("launch_page = \"last\"").opens_on_home());
        assert!(parse("launch_page = \"home\"").opens_on_home());
        assert!(parse("launch_page = \"nonsense\"").opens_on_home());
    }

    #[test]
    fn music_videos_are_automatic_unless_turned_off() {
        assert!(parse("").music_video_auto);
        assert!(!parse("music_video_auto = false").music_video_auto);
        let written = toml::to_string_pretty(&parse("music_video_auto = false")).unwrap();
        assert!(!parse(&written).music_video_auto);
    }
}
