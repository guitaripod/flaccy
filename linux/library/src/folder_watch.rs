//! Following the music folder on a thread of its own: hearing of changes to it, waiting until they are over, and noticing
//! what nobody would tell, such as a drive that was unplugged and is back.

use std::collections::HashSet;
use std::ffi::OsStr;
use std::path::{Path, PathBuf};
use std::sync::mpsc::{sync_channel, Receiver, SyncSender};
use std::time::{Duration, Instant};

use flaccy_shared::artwork_local;
use flaccy_shared::system_folders::is_system_folder;
use notify::event::{CreateKind, EventKind, ModifyKind, RemoveKind};
use notify::{ErrorKind, Event, RecommendedWatcher, RecursiveMode, Watcher};

use crate::medium::{file_system_of, medium_here, Medium};
use crate::os;
use crate::scanner::{holds_anything, is_song};

/// How closely a folder is followed.
#[derive(Clone, Copy, Debug)]
pub struct Pace {
    /// How often it is looked at for what nobody reports.
    pub look: Duration,
    /// How long nothing has changed when it has come to rest, so a song is not read while it is being copied.
    pub rest: Duration,
    /// How long that is waited for at first and at most, twice as long every time: somebody may be copying a library in for
    /// hours, and would like to see the first of it.
    pub patience: (Duration, Duration),
}

impl Default for Pace {
    fn default() -> Self {
        Self { look: Duration::from_secs(10), rest: Duration::from_secs(3), patience: (Duration::from_secs(15), Duration::from_secs(15 * 60)) }
    }
}

/// A scan that is due.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Due {
    pub reason: Reason,
    /// Whether the folder has not come to rest, so what was written a moment ago may be half there. Another scan follows.
    pub is_changing: bool,
    pub reports: Reports,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Reason {
    /// The folder is followed from now on.
    Start,
    /// Another folder is the music folder now.
    Chosen,
    Gone,
    Back,
    Changed,
}

impl Reason {
    pub fn describe(self) -> &'static str {
        match self {
            Self::Start => "first look at the music folder",
            Self::Chosen => "another music folder was chosen",
            Self::Gone => "the music folder is gone or empty",
            Self::Back => "the music folder is there now",
            Self::Changed => "the music folder changed",
        }
    }
}

/// How much of what changes in the folder is heard of.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Reports {
    Everything,
    /// What this computer changes, and nothing else: the folder is on a network drive.
    OnlyFromHere,
    /// Nothing, for the reason the system gave.
    Refused(String),
    /// Nothing yet: the folder is missing or empty.
    Away,
}

/// Follows the folder `place` names, which may become another one, and says when it should be scanned, first of all at
/// once. What changes in the folders `own` is Flaccy's doing. The thread ends when nobody listens any more.
pub fn follow(place: impl Fn() -> PathBuf + Send + 'static, own: Vec<PathBuf>, pace: Pace) -> async_channel::Receiver<Due> {
    let (sender, due) = async_channel::bounded(1);
    let thread = std::thread::Builder::new().name("flaccy-folder".into());
    let started = thread.spawn(move || {
        let mut follower = Follower::new(place, own, pace);
        let mut reason = Some(Reason::Start);
        while !sender.is_closed() {
            if let Some(reason) = reason {
                let _ = sender.send_blocking(follower.due(reason));
            }
            reason = follower.next();
        }
    });
    if let Err(error) = started {
        crate::logger::error("library", &format!("the music folder is not followed: {error}"));
    }
    due
}

struct Follower<P> {
    place: P,
    own: Vec<PathBuf>,
    pace: Pace,
    /// Holds one word at most, however much changes, so nobody has to go through a hundred thousand of them.
    tell: SyncSender<()>,
    changes: Receiver<()>,
    watch: FolderWatch,
    /// How long the next wait for the folder to come to rest may take, when the last one was given up.
    patience: Option<Duration>,
}

impl<P: Fn() -> PathBuf> Follower<P> {
    fn new(place: P, own: Vec<PathBuf>, pace: Pace) -> Self {
        let (tell, changes) = sync_channel(1);
        let watch = FolderWatch::begin(place(), &own, &tell);
        Self { place, own, pace, tell, changes, watch, patience: None }
    }

    fn due(&self, reason: Reason) -> Due {
        Due { reason, is_changing: self.patience.is_some(), reports: self.watch.reports.clone() }
    }

    /// Waits for a change, a look at the most, and says why the folder should be scanned, if it should.
    fn next(&mut self) -> Option<Reason> {
        let has_changed = self.patience.is_some() || self.changes.recv_timeout(self.pace.look).is_ok();
        let root = (self.place)();
        if root != self.watch.root {
            self.patience = None;
            self.watch = FolderWatch::begin(root, &self.own, &self.tell);
            return Some(Reason::Chosen);
        }
        if has_changed {
            self.let_it_rest();
        }
        if self.watch.holds() {
            return has_changed.then_some(Reason::Changed);
        }
        self.watch = FolderWatch::begin(root, &self.own, &self.tell);
        if self.watch.reports == Reports::Away {
            self.patience = None;
            return Some(Reason::Gone);
        }
        self.let_it_rest();
        Some(Reason::Back)
    }

    fn let_it_rest(&mut self) {
        let (first, longest) = self.pace.patience;
        let patience = self.patience.unwrap_or(first);
        self.patience = (!comes_to_rest(&self.changes, self.pace.rest, patience)).then(|| (patience * 2).min(longest));
    }
}

/// Waits until nothing has changed for as long as `rest`, but gives up after `patience`.
fn comes_to_rest(changes: &Receiver<()>, rest: Duration, patience: Duration) -> bool {
    const LOOKS: u32 = 6;
    let began = Instant::now();
    let mut quiet = 0;
    while quiet < LOOKS {
        if began.elapsed() >= patience {
            return false;
        }
        std::thread::sleep(rest / LOOKS);
        quiet = if changes.try_recv().is_ok() { 0 } else { quiet + 1 };
    }
    true
}

/// The watch on a folder, and the file system it was begun on.
struct FolderWatch {
    root: PathBuf,
    /// Hears of changes for as long as it is held.
    _watcher: Option<RecommendedWatcher>,
    /// A watch on the folder alone, ended and begun again at every look. Linux takes back every watch on a drive that is
    /// unplugged and tells nobody, and then there is none to end.
    probe: Option<RecommendedWatcher>,
    /// Nothing while the folder is missing or empty: the place a drive is mounted at is often there without the drive.
    volume: Option<u64>,
    reports: Reports,
}

impl FolderWatch {
    fn begin(root: PathBuf, own: &[PathBuf], tell: &SyncSender<()>) -> Self {
        let volume = volume_of(&root);
        let (watcher, reports) = match volume.map(|_| watch(&root, own, tell.clone())) {
            None => (None, Reports::Away),
            Some(Err(refusal)) => (None, Reports::Refused(refusal.to_string())),
            Some(Ok(watcher)) if matches!(medium_here(&root), Medium::Network(_)) => (Some(watcher), Reports::OnlyFromHere),
            Some(Ok(watcher)) => (Some(watcher), Reports::Everything),
        };
        let probe = watcher.as_ref().filter(|_| cfg!(target_os = "linux")).and_then(|_| probe_on(&root));
        Self { root, _watcher: watcher, probe, volume, reports }
    }

    /// Whether the folder is on the drive it was on when the watch began, or still away, and the watch still on it.
    fn holds(&mut self) -> bool {
        let is_still_on = self.probe.as_mut().is_none_or(|probe| {
            probe.unwatch(&self.root).is_ok() && probe.watch(&self.root, RecursiveMode::NonRecursive).is_ok()
        });
        is_still_on && volume_of(&self.root) == self.volume
    }
}

fn volume_of(root: &Path) -> Option<u64> {
    holds_anything(root).then(|| file_system_of(root))
}

fn probe_on(root: &Path) -> Option<RecommendedWatcher> {
    let mut probe = notify::recommended_watcher(|_: notify::Result<Event>| {}).ok()?;
    probe.watch(root, RecursiveMode::NonRecursive).ok()?;
    Some(probe)
}

fn watch(root: &Path, own: &[PathBuf], tell: SyncSender<()>) -> notify::Result<RecommendedWatcher> {
    let sieve = Sieve::of(root, own);
    let mut watcher = notify::recommended_watcher(move |event: notify::Result<Event>| {
        if event.is_ok_and(|event| sieve.lets_through(&event)) {
            let _ = tell.try_send(());
        }
    })?;
    watch_below(&mut watcher, root, &mut HashSet::new())?;
    Ok(watcher)
}

/// Watches `folder` and everything in it. Linux refuses the whole of it for the sake of one folder nobody may look into,
/// such as the `lost+found` of every ext4 drive, so the folders in it are then asked for one by one, without such a one.
fn watch_below(watcher: &mut RecommendedWatcher, folder: &Path, seen: &mut HashSet<PathBuf>) -> notify::Result<()> {
    let Err(refusal) = watcher.watch(folder, RecursiveMode::Recursive) else {
        return Ok(());
    };
    let is_about_another = refusal.paths.first().is_some_and(|refused| refused != folder);
    if !cfg!(target_os = "linux") || is_limit(&refusal) || !is_about_another {
        return Err(refusal);
    }
    for inside in folders_in(folder) {
        if seen.insert(os::canonical(&inside).unwrap_or_else(|_| inside.clone())) {
            match watch_below(watcher, &inside, seen) {
                Err(refusal) if is_limit(&refusal) => return Err(refusal),
                _ => {}
            }
        }
    }
    Ok(())
}

/// Whether the person has as many watches as the system gives them.
fn is_limit(refusal: &notify::Error) -> bool {
    matches!(refusal.kind, ErrorKind::MaxFilesWatch)
}

fn folders_in(folder: &Path) -> Vec<PathBuf> {
    let entries = std::fs::read_dir(folder).into_iter().flatten().flatten();
    entries.filter(|entry| !is_left_out(&entry.file_name())).map(|entry| entry.path()).filter(|path| path.is_dir()).collect()
}

/// Whether a scan passes by what has this name: what is hidden, and what a system keeps for itself. A network drive writes
/// its thumbnails and its recycle bin all day.
fn is_left_out(name: &OsStr) -> bool {
    let name = name.to_string_lossy();
    name.starts_with('.') || is_system_folder(&name)
}

/// Tells the changes after which a scan could find something new from all the others.
struct Sieve {
    /// The folder under the name it was given, and under its real one, which a link leads to.
    roots: [PathBuf; 2],
    /// Where in it Flaccy keeps files of its own.
    own: Vec<PathBuf>,
}

impl Sieve {
    fn of(root: &Path, own: &[PathBuf]) -> Self {
        let real = |path: &Path| os::canonical(path).unwrap_or_else(|_| path.to_path_buf());
        let roots = [root.to_path_buf(), real(root)];
        let inside = |folder: &PathBuf| real(folder).strip_prefix(&roots[1]).ok().map(Path::to_path_buf);
        let own = own.iter().filter_map(inside).filter(|inside| !inside.as_os_str().is_empty()).collect();
        Self { roots, own }
    }

    fn lets_through(&self, event: &Event) -> bool {
        match event.kind {
            _ if event.need_rescan() => true,
            EventKind::Access(_) | EventKind::Other => false,
            kind => event.paths.iter().any(|path| self.is_worth_a_scan(path) && !is_other_file(kind, path)),
        }
    }

    fn is_worth_a_scan(&self, path: &Path) -> bool {
        let inside = self.roots.iter().find_map(|root| path.strip_prefix(root).ok()).or_else(|| path.file_name().map(Path::new));
        inside.is_none_or(|inside| !self.own.iter().any(|own| inside.starts_with(own)) && !inside.iter().any(is_left_out))
    }
}

/// Whether `kind` happened to a file that is neither a song nor a picture, such as a download that is not complete or the
/// database of another player, which may be written to all day.
fn is_other_file(kind: EventKind, path: &Path) -> bool {
    let is_picture = path.file_name().and_then(OsStr::to_str).is_some_and(artwork_local::is_candidate);
    if path.extension().is_none() || is_song(path) || is_picture {
        return false;
    }
    match kind {
        EventKind::Create(CreateKind::File) | EventKind::Modify(ModifyKind::Data(_)) | EventKind::Remove(RemoveKind::File) => true,
        EventKind::Create(CreateKind::Folder) | EventKind::Remove(_) => false,
        _ => path.is_file(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::fingerprint::fixtures::TempDir;
    use notify::event::{DataChange, Flag, RenameMode};
    use std::fs;

    const WRITTEN: EventKind = EventKind::Modify(ModifyKind::Data(DataChange::Any));

    fn matters(kind: EventKind, path: &str) -> bool {
        let sieve = Sieve { roots: ["/srv/.media/music".into(), "/disk/music".into()], own: vec!["server-data".into()] };
        sieve.lets_through(&Event::new(kind).add_path(path.into()))
    }

    #[test]
    fn only_what_a_scan_reads_starts_one() {
        for kind in [EventKind::Any, WRITTEN] {
            for root in ["/srv/.media/music", "/disk/music"] {
                for read in ["Album/01.flac", "Album/01.MP3", "Album/cover.jpg", "Album", "R.E.M", "01.flac"] {
                    let is_file_of_another_kind = read == "R.E.M" && kind == WRITTEN;
                    assert_eq!(matters(kind, &format!("{root}/{read}")), !is_file_of_another_kind, "{read}");
                }
                for passed_by in ["Album/.01.flac.part", ".cache/01.flac", "#recycle/Album/01.flac", "Album/@eaDir/01.flac", "server-data/cover.jpg"] {
                    assert!(!matters(kind, &format!("{root}/{passed_by}")), "{passed_by}");
                }
            }
        }
        assert!(matters(EventKind::Create(CreateKind::Folder), "/disk/music/Vol. 2"));
        assert!(matters(EventKind::Remove(RemoveKind::Folder), "/disk/music/Vol. 2"));
        assert!(matters(EventKind::Modify(ModifyKind::Name(RenameMode::Any)), "/disk/music/Vol. 2"));
    }

    #[test]
    fn what_other_programs_keep_beside_the_songs_starts_none() {
        for other in ["library.db", "library.db-wal", "Album/01.flac.part", "Album/rip.log"] {
            let path = format!("/disk/music/{other}");
            assert!(!matters(WRITTEN, &path) && !matters(EventKind::Create(CreateKind::File), &path), "{other}");
            assert!(!matters(EventKind::Remove(RemoveKind::File), &path), "{other}");
        }
        assert!(!matters(EventKind::Access(notify::event::AccessKind::Any), "/disk/music/Album/01.flac"));
    }

    #[test]
    fn a_path_told_under_a_name_nobody_knows_is_judged_by_its_own() {
        assert!(matters(EventKind::Any, "/private/disk/.music/Album/01.flac"));
        assert!(!matters(EventKind::Any, "/private/disk/.music/Album/.DS_Store"));
    }

    #[test]
    fn more_changes_than_the_system_can_tell_of_count_as_one() {
        let sieve = Sieve { roots: ["/disk/music".into(), "/disk/music".into()], own: Vec::new() };
        assert!(sieve.lets_through(&Event::new(EventKind::Other).set_flag(Flag::Rescan)));
        assert!(!sieve.lets_through(&Event::new(EventKind::Other)));
    }

    #[cfg(unix)]
    #[test]
    fn its_own_files_start_none_when_a_link_leads_to_the_music() {
        let dir = TempDir::new("watch-link");
        fs::create_dir_all(dir.path().join("disk/flaccy")).unwrap();
        let link = dir.path().join("Music");
        std::os::unix::fs::symlink(dir.path().join("disk"), &link).unwrap();
        let sieve = Sieve::of(&link, &[dir.path().join("disk/flaccy"), dir.path().join("elsewhere"), dir.path().join("disk")]);
        assert_eq!(sieve.own, [PathBuf::from("flaccy")]);
        assert!(!sieve.is_worth_a_scan(&link.join("flaccy/cover.jpg")));
        assert!(sieve.is_worth_a_scan(&link.join("Album/cover.jpg")));
    }

    const QUICK: Pace = Pace {
        look: Duration::from_millis(40),
        rest: Duration::from_millis(120),
        patience: (Duration::from_millis(500), Duration::from_millis(1_000)),
    };

    /// What is due next, within ten seconds.
    fn next(due: &async_channel::Receiver<Due>) -> Due {
        for _ in 0..1_000 {
            if let Ok(due) = due.try_recv() {
                return due;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        panic!("no scan is due");
    }

    fn due(reason: Reason, reports: Reports) -> Due {
        Due { reason, is_changing: false, reports }
    }

    #[test]
    fn a_folder_is_followed_from_its_first_song_to_another_one() {
        let dir = TempDir::new("watch-follow");
        let (first, second) = (dir.path().join("first"), dir.path().join("second"));
        fs::create_dir_all(&second).unwrap();
        fs::write(second.join("1.flac"), b"song").unwrap();
        let place = std::sync::Arc::new(std::sync::Mutex::new(first.clone()));
        let chosen = std::sync::Arc::clone(&place);
        let told = follow(move || chosen.lock().unwrap().clone(), Vec::new(), QUICK);
        assert_eq!(next(&told), due(Reason::Start, Reports::Away));

        fs::create_dir(&first).unwrap();
        fs::write(first.join("1.flac"), b"song").unwrap();
        assert_eq!(next(&told), due(Reason::Back, Reports::Everything));
        fs::create_dir(first.join("Album")).unwrap();
        assert_eq!(next(&told), due(Reason::Changed, Reports::Everything));
        fs::write(first.join("Album/2.flac"), b"song").unwrap();
        assert_eq!(next(&told), due(Reason::Changed, Reports::Everything), "a folder that is new is followed too");

        *place.lock().unwrap() = second.clone();
        assert_eq!(next(&told), due(Reason::Chosen, Reports::Everything));
        fs::write(second.join("2.flac"), b"song").unwrap();
        assert_eq!(next(&told), due(Reason::Changed, Reports::Everything));
        fs::remove_dir_all(&second).unwrap();
        while next(&told) != due(Reason::Gone, Reports::Away) {}
    }

    #[test]
    fn the_first_of_a_long_copy_is_not_kept_waiting_for_the_last() {
        let dir = TempDir::new("watch-copy");
        let song = dir.path().join("1.flac");
        fs::write(&song, b"song").unwrap();
        let root = dir.path().to_path_buf();
        let told = follow(move || root.clone(), Vec::new(), QUICK);
        assert_eq!(next(&told).reason, Reason::Start);

        let copying = std::thread::spawn(move || {
            for _ in 0..120 {
                fs::OpenOptions::new().append(true).open(&song).and_then(|mut file| std::io::Write::write_all(&mut file, b"more")).unwrap();
                std::thread::sleep(Duration::from_millis(20));
            }
        });
        for _ in 0..2 {
            assert_eq!(next(&told), Due { reason: Reason::Changed, is_changing: true, reports: Reports::Everything });
            assert!(!copying.is_finished());
        }
        while next(&told).is_changing {}
        assert!(copying.is_finished(), "the last scan comes after the last change");
    }

    /// Every ext4 drive has a `lost+found` only the system may look into.
    #[cfg(unix)]
    #[test]
    fn folders_nobody_may_look_into_do_not_keep_the_others_from_being_followed() {
        use std::os::unix::fs::PermissionsExt;

        let dir = TempDir::new("watch-closed");
        let closed = ["lost+found", "Band/Closed"].map(|name| dir.path().join(name));
        fs::create_dir_all(dir.path().join("Band/Open/Deep")).unwrap();
        for closed in &closed {
            fs::create_dir(closed).unwrap();
            fs::set_permissions(closed, fs::Permissions::from_mode(0o000)).unwrap();
        }
        std::os::unix::fs::symlink(dir.path(), dir.path().join("Band/Around")).unwrap();
        let root = dir.path().to_path_buf();
        let told = follow(move || root.clone(), Vec::new(), QUICK);
        let heard: Vec<Due> = ["", "Band/1.flac", "Band/Open/Deep/1.flac"]
            .iter()
            .map(|song| {
                if !song.is_empty() {
                    fs::write(dir.path().join(song), b"song").unwrap();
                }
                next(&told)
            })
            .collect();
        for closed in &closed {
            fs::set_permissions(closed, fs::Permissions::from_mode(0o755)).unwrap();
        }
        let changed = || due(Reason::Changed, Reports::Everything);
        assert_eq!(heard, [due(Reason::Start, Reports::Everything), changed(), changed()]);
    }
}
