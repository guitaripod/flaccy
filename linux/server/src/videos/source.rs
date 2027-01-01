//! Where the videos come from: YouTube through yt-dlp and ffmpeg, or a stand-in under test.

use std::path::Path;
use std::process::{Command, Stdio};
use std::sync::Arc;

use flaccy_library::music_video::align::{self, Alignment};
use flaccy_library::music_video::download::{self, Stop, CHUNK_BYTES};
use flaccy_library::music_video::search::{self, SearchOutcome};
use flaccy_library::music_video::stream::{self, Codec};
use flaccy_library::tools::resolve_tool;

/// The tallest picture fetched. YouTube offers H.264, the one codec every Apple TV decodes in hardware, up to this.
const MAX_HEIGHT: i32 = 1080;

/// What finds, fetches and listens to videos.
pub trait VideoSource: Send + Sync {
    fn search(&self, title: &str, artist: &str) -> SearchOutcome;

    /// Writes the video, without its sound and ready to be played from the start, to `file`. `unwanted` is asked
    /// between steps, and the fetch gives up once it says so.
    fn fetch(&self, video_id: &str, file: &Path, unwanted: &dyn Fn() -> bool) -> Result<(), String>;

    /// Lines the video's own sound up with the song at `song`. The outer `None` means the sound could not be had, which
    /// is worth another try; the inner one that the two recordings do not match.
    fn align(&self, video_id: &str, song: &Path, scratch: &Path) -> Option<Option<Alignment>>;
}

/// A source to open the server with.
#[derive(Clone)]
pub struct SourceHandle(pub Arc<dyn VideoSource>);

impl std::fmt::Debug for SourceHandle {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str("SourceHandle")
    }
}

pub struct YouTube;

impl YouTube {
    /// The program this computer lacks, if any.
    pub fn missing_tool() -> Option<&'static str> {
        ["yt-dlp", "ffmpeg"].into_iter().find(|name| resolve_tool(name).is_none())
    }
}

impl VideoSource for YouTube {
    fn search(&self, title: &str, artist: &str) -> SearchOutcome {
        search::search(title, artist)
    }

    fn fetch(&self, video_id: &str, file: &Path, unwanted: &dyn Fn() -> bool) -> Result<(), String> {
        let part = file.with_extension("part");
        let _ = std::fs::remove_file(&part);
        let now = chrono::Utc::now().timestamp();
        let (stream, _) = stream::resolve(video_id, MAX_HEIGHT, &[Codec::H264], false, now)?;
        if unwanted() {
            return Err(super::UNWANTED.to_owned());
        }
        if !stream::await_ready(&stream.url) {
            return Err("YouTube refused to serve this video's stream".to_owned());
        }
        let fetched = download::download(&stream.url, &part, CHUNK_BYTES, u64::MAX, &mut |size| has_room(file, size), &mut |_, _| {}, unwanted)
            .map_err(explain)
            .and_then(|_| put_index_first(&part, file));
        let _ = std::fs::remove_file(&part);
        fetched
    }

    fn align(&self, video_id: &str, song: &Path, scratch: &Path) -> Option<Option<Alignment>> {
        let sound = stream::download_audio(video_id, scratch)?;
        let found = align::estimate(&song.to_string_lossy(), &sound.to_string_lossy());
        let _ = std::fs::remove_file(sound);
        Some(found)
    }
}

/// How much of the disk is left alone.
const SPARE_BYTES: u64 = 5_000_000_000;

/// Whether a video of `size` bytes fits twice, once as it arrives and once put in order. A disk nobody can read counts
/// as roomy; the write then says what is wrong.
fn has_room(file: &Path, size: u64) -> bool {
    let folder = file.parent().unwrap_or(file);
    crate::storage::free_at(folder).is_none_or(|free| free > SPARE_BYTES + size * 2)
}

fn explain(stop: Stop) -> String {
    match stop {
        Stop::Preempted => super::UNWANTED.to_owned(),
        Stop::NoRoom { need } => format!("the disk has no room for this video ({} MB)", need / 1_000_000),
        Stop::Refused => "YouTube refused to serve this video's stream".to_owned(),
        Stop::Failed(_, message) => message,
    }
}

/// Rewrites the download with its index in front of the picture, so a player starts after the first bytes and seeks
/// anywhere with one request. Nothing is encoded again.
fn put_index_first(part: &Path, file: &Path) -> Result<(), String> {
    let ffmpeg = resolve_tool("ffmpeg").ok_or("ffmpeg isn't installed")?;
    let ordered = file.with_extension("ordered");
    let output = Command::new(ffmpeg)
        .args(["-v", "error", "-nostdin", "-y", "-i"])
        .arg(part)
        .args(["-map", "0:v:0", "-c", "copy", "-movflags", "+faststart", "-f", "mp4"])
        .arg(&ordered)
        .stdin(Stdio::null())
        .output()
        .map_err(|error| format!("could not start ffmpeg: {error}"))?;
    let placed = if output.status.success() {
        std::fs::rename(&ordered, file).map_err(|error| format!("could not keep the video: {error}"))
    } else {
        Err(format!("ffmpeg could not read the video: {}", String::from_utf8_lossy(&output.stderr).trim()))
    };
    let _ = std::fs::remove_file(ordered);
    placed
}
