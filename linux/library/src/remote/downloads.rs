//! The songs a person asked to keep on this computer, fetched three at a time
//! until every one is here.
//!
//! What is still to come is written down beside the kept files, so closing the
//! app only pauses it. A server that stops answering keeps its songs waiting
//! until it answers again, a song the server cannot send is given up with its
//! reason, and what only the person can put right (a full disk, a changed
//! password) holds the songs back and says so. Mirrors
//! `Features/Remote/RemoteDownloadQueue.swift` of the Apple clients.

use super::cache::Location;
use super::client::RemoteError;
use super::manager::{CacheEvent, FetchError, Manager};
use super::redact::redact;
use flaccy_shared::remote::download_ledger::{DownloadLedger, DownloadProgress};
use flaccy_shared::remote::remote_path;
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard};

const PARALLEL_DOWNLOADS: usize = 3;
const TRIES_PER_SONG: u32 = 3;
const FILE_NAME: &str = "downloads.json";

/// What the queue is doing, as a button beside a list says it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Standing {
    Idle,
    Downloading,
    Paused,
    WaitingForConnection,
    /// Nothing more can be fetched until the person puts something right.
    Stuck(String),
}

/// The queue as it is written down between launches.
#[derive(Default, Serialize, Deserialize)]
struct Written {
    #[serde(default)]
    paused: bool,
    #[serde(default)]
    songs: Vec<String>,
}

#[derive(Default)]
struct Queue {
    ledger: DownloadLedger,
    paused: bool,
    workers: usize,
    /// Songs a worker holds, which may have been taken out of the ledger since.
    in_hand: HashSet<String>,
    tries: HashMap<String, u32>,
    /// Servers that answer but give nothing until the person acts, and why.
    refused: HashMap<String, String>,
    /// Why nothing can be written on this computer.
    disk: Option<String>,
    done: usize,
    failure: Option<String>,
    speaks: bool,
}

/// What a fetch that ended means for its song.
enum Verdict {
    Here,
    /// The song or its server left the library.
    Gone,
    /// The server is out of reach; its songs wait for it.
    Away,
    /// The server or the network failed in a way that can pass.
    MayPass(String),
    Refused(String),
    DiskFailed(String),
}

/// The queue and the file it is written to.
pub(super) struct Downloads {
    file: PathBuf,
    queue: Mutex<Queue>,
}

impl Downloads {
    /// Reads what an earlier run left; nothing is fetched before `resume_pins`.
    pub(super) fn open(folder: &Path) -> Self {
        let file = folder.join(FILE_NAME);
        let written: Written = std::fs::read_to_string(&file)
            .ok()
            .and_then(|text| serde_json::from_str(&text).ok())
            .unwrap_or_default();
        let mut queue = Queue { paused: written.paused, ..Default::default() };
        queue.ledger.add(written.songs.into_iter().filter(|path| remote_path::is_remote(path)));
        Self { file, queue: Mutex::new(queue) }
    }

    fn lock(&self) -> MutexGuard<'_, Queue> {
        self.queue.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    /// Writes the queue through a temporary file, so a crash never leaves half
    /// of one. The caller holds the lock, which keeps the writes in order.
    fn write(&self, queue: &Queue) {
        let written = Written { paused: queue.paused, songs: queue.ledger.paths() };
        let staging = self.file.with_extension("json.tmp");
        let outcome = self
            .file
            .parent()
            .map_or(Ok(()), std::fs::create_dir_all)
            .and_then(|()| std::fs::write(&staging, serde_json::to_vec(&written)?))
            .and_then(|()| std::fs::rename(&staging, &self.file));
        if let Err(error) = outcome {
            crate::logger::warn("remote", &format!("the download queue was not written down: {error}"));
        }
    }
}

impl Manager {
    /// Keeps the songs on this computer: moves what is cached into the kept
    /// folder and downloads the rest, on worker threads. Asking for songs also
    /// ends a pause and tries again what stood in the way.
    pub fn pin(self: &Arc<Self>, songs: Vec<(String, String)>) {
        self.enqueue(songs, true);
    }

    /// Keeps songs without a word, for the ones the app fetches again by itself.
    pub(super) fn pin_quietly(self: &Arc<Self>, songs: Vec<(String, String)>) {
        self.enqueue(songs, false);
    }

    fn enqueue(self: &Arc<Self>, songs: Vec<(String, String)>, asked: bool) {
        let paths: Vec<String> = songs
            .iter()
            .map(|(server, song)| remote_path::encode(server, song))
            .filter(|path| !self.is_downloaded(path))
            .collect();
        if paths.is_empty() {
            return;
        }
        {
            let mut queue = self.downloads.lock();
            queue.ledger.add(paths);
            if asked {
                queue.speaks = true;
                queue.paused = false;
                queue.disk = None;
                queue.refused.clear();
            }
            self.downloads.write(&queue);
        }
        self.wake_downloads();
        self.emit(CacheEvent::Changed);
    }

    /// Stops keeping the songs, those still on their way included: their kept
    /// files are deleted and they stream from the server again.
    pub fn unpin(&self, songs: &[(String, String)]) {
        let leaving: HashSet<String> = songs.iter().map(|(server, song)| remote_path::encode(server, song)).collect();
        self.leave_queue(|path| leaving.contains(path));
        for (server, song) in songs {
            self.forget(server, song, Location::Pinned);
        }
        self.emit(CacheEvent::Changed);
    }

    /// Takes the songs out of the queue that `gone` names.
    pub(super) fn leave_queue(&self, gone: impl Fn(&str) -> bool) {
        let mut queue = self.downloads.lock();
        let leaving: Vec<String> = queue.ledger.paths().into_iter().filter(|path| gone(path)).collect();
        if leaving.is_empty() {
            return;
        }
        queue.ledger.remove(&leaving);
        if queue.ledger.is_empty() {
            queue.speaks = false;
            queue.end_run();
        }
        self.downloads.write(&queue);
    }

    /// Carries on with what was still to come when the app last closed: the
    /// songs written down, and kept songs that are not whole.
    pub fn resume_pins(self: &Arc<Self>) {
        let unfinished: Vec<String> = self
            .store()
            .scan(Location::Pinned)
            .into_iter()
            .filter(|(_, sidecar)| !sidecar.is_complete())
            .map(|(_, sidecar)| sidecar.rel_path())
            .collect();
        {
            let mut queue = self.downloads.lock();
            let here: Vec<String> = queue.ledger.paths().into_iter().filter(|path| self.is_downloaded(path)).collect();
            queue.ledger.remove(&here);
            let added = queue.ledger.add(unfinished);
            if !here.is_empty() || !added.is_empty() {
                self.downloads.write(&queue);
            }
            if queue.ledger.is_empty() {
                return;
            }
            queue.speaks = true;
            crate::logger::info("remote", &format!("carrying on with {} downloads", queue.ledger.count()));
        }
        self.wake_downloads();
        self.emit(CacheEvent::Changed);
    }

    /// Fetches nothing more until `resume_downloads`, also after a restart. The
    /// songs in hand are finished first.
    pub fn pause_downloads(&self) {
        {
            let mut queue = self.downloads.lock();
            queue.paused = true;
            self.downloads.write(&queue);
        }
        self.emit(CacheEvent::Changed);
    }

    /// Goes on after a pause, or tries again after something was put right.
    pub fn resume_downloads(self: &Arc<Self>) {
        {
            let mut queue = self.downloads.lock();
            queue.paused = false;
            queue.disk = None;
            queue.refused.clear();
            self.downloads.write(&queue);
        }
        self.wake_downloads();
        self.emit(CacheEvent::Changed);
    }

    /// Tries the server's songs again after its address or sign-in was changed.
    pub(super) fn forgive(self: &Arc<Self>, server: &str) {
        self.downloads.lock().refused.remove(server);
        self.wake_downloads();
    }

    /// Whether the song is waiting to be downloaded or being downloaded.
    pub fn is_queued(&self, rel_path: &str) -> bool {
        self.downloads.lock().ledger.contains(rel_path)
    }

    /// How far these songs have got on their way to this computer.
    pub fn download_progress(&self, rel_paths: &[String]) -> DownloadProgress {
        let here = rel_paths.iter().filter(|path| self.is_downloaded(path)).count();
        let queue = self.downloads.lock();
        let queued = if queue.ledger.is_empty() {
            0
        } else {
            rel_paths.iter().filter(|path| queue.ledger.contains(path) && !self.is_downloaded(path)).count()
        };
        DownloadProgress::of(rel_paths.len(), here, queued)
    }

    pub fn downloads_standing(&self) -> Standing {
        let queue = self.downloads.lock();
        if queue.ledger.is_empty() {
            return Standing::Idle;
        }
        if queue.paused {
            return Standing::Paused;
        }
        if !queue.ledger.fetching().is_empty() {
            return Standing::Downloading;
        }
        if let Some(reason) = &queue.disk {
            return Standing::Stuck(reason.clone());
        }
        let servers: HashSet<String> = queue.ledger.waiting().iter().filter_map(|path| server_of(path)).collect();
        if servers.iter().any(|server| !queue.refused.contains_key(server) && self.is_reachable(server)) {
            Standing::Downloading
        } else if let Some(reason) = servers.iter().find_map(|server| queue.refused.get(server)) {
            Standing::Stuck(reason.clone())
        } else {
            Standing::WaitingForConnection
        }
    }

    /// Starts as many workers as there are songs that can be fetched now.
    pub(super) fn wake_downloads(self: &Arc<Self>) {
        let missing = {
            let mut queue = self.downloads.lock();
            let ready = queue.ledger.waiting().iter().filter(|path| !self.is_held(&queue, path)).take(PARALLEL_DOWNLOADS).count();
            let missing = ready.min(PARALLEL_DOWNLOADS.saturating_sub(queue.workers));
            queue.workers += missing;
            missing
        };
        for _ in 0..missing {
            let manager = Arc::clone(self);
            let spawned = std::thread::Builder::new()
                .name("flaccy-download".into())
                .spawn(move || manager.work_through_downloads());
            if spawned.is_err() {
                self.downloads.lock().workers -= 1;
                crate::logger::warn("remote", "download thread could not start");
            }
        }
    }

    fn work_through_downloads(&self) {
        while let Some((path, server, song)) = self.next_download() {
            let outcome = self.pin_one(&server, &song);
            let verdict = self.verdict(&path, &server, outcome);
            self.settle_download(&path, &server, &song, verdict);
        }
    }

    /// Takes the next song in hand, or lets the worker go when there is none.
    /// Both happen under one lock, so a song added meanwhile finds a worker.
    fn next_download(&self) -> Option<(String, String, String)> {
        let mut queue = self.downloads.lock();
        let limit = queue.ledger.fetching().len() + 1;
        let next = {
            let held: HashSet<String> = queue.ledger.waiting().iter().filter(|path| self.is_held(&queue, path)).cloned().collect();
            queue.ledger.start(limit, |path| held.contains(path)).pop()
        };
        let decoded = next.and_then(|path| remote_path::decode(&path).map(|(server, song)| (path, server, song)));
        match &decoded {
            Some((path, _, _)) => {
                queue.in_hand.insert(path.clone());
            }
            None => queue.workers -= 1,
        }
        decoded
    }

    fn is_held(&self, queue: &Queue, path: &str) -> bool {
        queue.paused
            || queue.disk.is_some()
            || queue.in_hand.contains(path)
            || server_of(path).is_some_and(|server| queue.refused.contains_key(&server) || !self.is_reachable(&server))
    }

    fn verdict(&self, path: &str, server: &str, outcome: Result<(), FetchError>) -> Verdict {
        let Err(error) = outcome else { return Verdict::Here };
        crate::logger::warn("remote", &format!("download of {path} failed: {}", redact(&error.to_string())));
        let reason = error.to_string();
        match error {
            FetchError::UnknownSong | FetchError::UnknownServer => Verdict::Gone,
            FetchError::Disk(_) => Verdict::DiskFailed(reason),
            FetchError::Remote(error) if needs_person(&error) => Verdict::Refused(reason),
            FetchError::Remote(RemoteError::Rejected { .. } | RemoteError::RangeRefused { .. })
            | FetchError::BadResponse(_)
            | FetchError::Changed
            | FetchError::Stalled => Verdict::MayPass(reason),
            FetchError::Remote(_) => self.verdict_of_server(server, reason),
        }
    }

    /// Asks the server whether it is there, which tells a song it cannot send
    /// from a server, or a proxy in front of it, that is out of order.
    fn verdict_of_server(&self, server: &str, reason: String) -> Verdict {
        let Some(client) = self.client(server) else { return Verdict::Gone };
        match client.call("ping", &[]) {
            Ok(_) => {
                self.set_reachable(server, true);
                Verdict::MayPass(reason)
            }
            Err(error) if needs_person(&error) => Verdict::Refused(error.message()),
            Err(_) => {
                self.set_reachable(server, false);
                Verdict::Away
            }
        }
    }

    fn settle_download(&self, path: &str, server: &str, song: &str, verdict: Verdict) {
        let mut let_go = false;
        let mut words = None;
        {
            let mut queue = self.downloads.lock();
            queue.in_hand.remove(path);
            if !queue.ledger.contains(path) {
                let_go = true;
            } else {
                match verdict {
                    Verdict::Here => {
                        queue.done += 1;
                        queue.leave(path);
                    }
                    Verdict::Gone => queue.leave(path),
                    Verdict::Away => queue.ledger.resume(path),
                    Verdict::Refused(reason) => {
                        queue.ledger.resume(path);
                        words = queue.refused.insert(server.to_string(), reason.clone()).is_none().then_some(reason);
                    }
                    Verdict::DiskFailed(reason) => {
                        queue.ledger.resume(path);
                        words = queue.disk.replace(reason.clone()).is_none().then_some(reason);
                    }
                    Verdict::MayPass(reason) => {
                        let tries = queue.tries.entry(path.to_string()).or_default();
                        *tries += 1;
                        if *tries < TRIES_PER_SONG {
                            queue.ledger.retry_later(path);
                        } else {
                            queue.leave(path);
                            let_go = true;
                            if queue.failure.is_none() {
                                queue.failure = Some(self.failure_words(server, song, &reason));
                            }
                        }
                    }
                }
                words = words.map(|reason| stuck_words(&reason));
                if queue.ledger.is_empty() {
                    words = queue.end_run();
                }
                self.downloads.write(&queue);
            }
        }
        if let_go {
            self.forget(server, song, Location::Pinned);
        }
        if let Some(words) = words {
            self.emit(CacheEvent::Toast(words));
        }
        self.emit(CacheEvent::Changed);
    }

    fn failure_words(&self, server: &str, song: &str, reason: &str) -> String {
        let title = self.song_title(server, song).unwrap_or_else(|| "a song".to_string());
        format!("Couldn’t download “{title}” — {reason} Check the connection and choose Download again.")
    }
}

impl Queue {
    fn leave(&mut self, path: &str) {
        self.tries.remove(path);
        self.ledger.remove(&[path]);
    }

    /// Forgets the run whose last song was dealt with and returns what to say
    /// about it, `None` when nobody asked for it.
    fn end_run(&mut self) -> Option<String> {
        let done = std::mem::take(&mut self.done);
        let failure = self.failure.take();
        self.tries.clear();
        self.refused.clear();
        self.disk = None;
        if !std::mem::take(&mut self.speaks) {
            return None;
        }
        failure.or_else(|| {
            let noun = if done == 1 { "song" } else { "songs" };
            (done > 0).then(|| format!("Downloaded {done} {noun}. They stay on this computer until you remove the download."))
        })
    }
}

fn stuck_words(reason: &str) -> String {
    format!("Downloads stopped — {reason} Then choose Try Again on the Download button.")
}

/// Whether nothing comes from the server until the person changes something.
fn needs_person(error: &RemoteError) -> bool {
    match error {
        RemoteError::BadAddress
        | RemoteError::KeyChanged { .. }
        | RemoteError::WrongCredentials { .. }
        | RemoteError::JellyfinWithoutSubfin { .. }
        | RemoteError::SubfinSignIn { .. } => true,
        RemoteError::Unreachable { .. }
        | RemoteError::Tls { .. }
        | RemoteError::NotOpenSubsonic { .. }
        | RemoteError::Rejected { .. }
        | RemoteError::Incomplete { .. }
        | RemoteError::RangeRefused { .. } => false,
    }
}

fn server_of(path: &str) -> Option<String> {
    remote_path::decode(path).map(|(server, _)| server)
}
