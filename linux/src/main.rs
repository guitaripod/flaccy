mod album_volume;
mod app;
mod apple_apps;
mod caches;
pub(crate) use flaccy_library::artist_names;
mod artwork_image;
mod artwork_search;
mod local_artwork;
mod chart_card;
mod chart_queue;
mod closed_library;
mod codecs;
mod config;
pub(crate) use flaccy_library::db;
mod discover;
mod downloads;
mod enrichment;
mod eq;
mod events;
mod filters;
pub(crate) use flaccy_library::fingerprint;
pub(crate) use flaccy_library::folder_covers;
pub(crate) use flaccy_library::folder_watch;
mod frame_stats;
mod free_space;
mod home_data;
mod home_state;
pub(crate) use flaccy_library::hygiene;
mod history_sync;
mod korean_lines;
mod lastfm;
mod launch_probe;
pub(crate) use flaccy_library::library;
/// The load bar mirrors `FlaccyCore.LibraryLoadProgress` and lives in the
/// `flaccy-shared` workspace member, whose tests build on any machine — the
/// Mac that owns the Apple clients has no GStreamer for this crate. Re-exported
/// at the crate root so every `crate::load_progress::…` path still resolves.
pub(crate) use flaccy_shared::load_progress;
pub(crate) use flaccy_library::logger;
mod lyric_share;
mod lyrics;
mod meaning;
mod mpris;
mod music_folder;
mod musicvideo;
mod palette;
mod play_on;
mod player;
mod precache;
pub(crate) use flaccy_library::recap;
mod reader_clock;
mod reexport_drill;
mod release_notes;
mod remote;
mod remote_drill;
mod render;
mod samples;
pub(crate) use flaccy_library::scanner;
mod scrobbler;
mod search;
mod scrub_drill;
mod server_sync;
mod songlink;
mod sound_check;
mod station;
mod suggested;
mod theme;
mod ui;
pub(crate) use flaccy_library::versions;
mod wantlist;

use adw::prelude::*;
use gtk::glib;

const APP_ID: &str = "cc.midgarcorp.Flaccy";
const DEMO_APP_ID: &str = "cc.midgarcorp.Flaccy.Demo";

fn app_id() -> &'static str {
    if config::demo_mode() { DEMO_APP_ID } else { APP_ID }
}

fn main() -> glib::ExitCode {
    if std::env::args().any(|arg| arg == "--version") {
        println!("flaccy {}", env!("CARGO_PKG_VERSION"));
        return glib::ExitCode::SUCCESS;
    }
    if std::env::args().any(|arg| arg == "--doctor") {
        return codecs::report();
    }
    let smoke = std::env::args().any(|arg| arg == "--smoke");
    if std::env::args().any(|arg| arg == "--demo") {
        std::env::set_var("FLACCY_DEMO", "1");
    }
    if let Some(data_dir) = dirs::data_dir() {
        logger::init(&data_dir.join("flaccy"));
    }
    logger::info(
        "lifecycle",
        &format!(
            "flaccy {} starting (smoke={smoke})",
            env!("CARGO_PKG_VERSION")
        ),
    );
    if let Err(err) = gst::init() {
        logger::error("playback", &format!("gstreamer init failed: {err}"));
        return cannot_start(smoke, codecs::Obstacle::Engine(err.to_string()));
    }
    eq::register();
    let missing = codecs::missing();
    if !missing.is_empty() {
        logger::warn("playback", &format!("GStreamer lacks {missing:?}: {}", codecs::remedy()));
    }
    if missing.contains(&codecs::Part::Base) {
        return cannot_start(smoke, codecs::Obstacle::NoPlayer);
    }
    if !lastfm::keys_available() {
        logger::warn("auth", "built without Last.fm keys; scrobbling UI hidden");
    }

    if std::env::args().any(|arg| arg == "--import-history") {
        return run_headless_import();
    }

    let application = adw::Application::builder()
        .application_id(app_id())
        .flags(gtk::gio::ApplicationFlags::HANDLES_OPEN)
        .build();
    application.connect_startup(|_| reader_clock::tell_the_texts());
    application.connect_activate(move |app| app::activate(app, smoke));
    application.connect_open(move |app, files, _| {
        app::activate(app, smoke);
        for file in files {
            server_sync::deliver(&file.uri());
        }
    });

    let args: Vec<String> = std::env::args()
        .filter(|arg| arg != "--smoke" && arg != "--demo")
        .collect();
    application.run_with_args(&args)
}

/// Ends a start that cannot play anything, with a window that says why unless this is only a check of the start itself.
fn cannot_start(smoke: bool, obstacle: codecs::Obstacle) -> glib::ExitCode {
    if smoke {
        return glib::ExitCode::FAILURE;
    }
    codecs::explain(app_id(), obstacle)
}

/// Brings the authenticated user's Last.fm history into the local database
/// without opening the GUI (so it never contends for the single-instance lock),
/// then exits: the first run pulls everything and resumes where it stopped,
/// later runs pull what arrived since.
fn run_headless_import() -> glib::ExitCode {
    let Some(session) = config::load_session() else {
        eprintln!("not signed in to Last.fm — nothing to sync");
        return glib::ExitCode::FAILURE;
    };
    if !lastfm::keys_available() {
        eprintln!("this build has no Last.fm API keys");
        return glib::ExitCode::FAILURE;
    }
    let db_path = db::default_db_path();
    let legacy_page = config::load().import_page_cursor.max(1);
    logger::info(
        "history",
        &format!("headless history sync for {} starting", session.username),
    );
    match history_sync::sync_blocking(&db_path, &session, legacy_page) {
        Ok(stored) => {
            println!("synced {stored} new plays for {}", session.username);
            glib::ExitCode::SUCCESS
        }
        Err(reason) => {
            eprintln!("history sync stopped: {reason}");
            glib::ExitCode::FAILURE
        }
    }
}
