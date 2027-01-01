use std::sync::atomic::AtomicUsize;

use flaccy_library::music_video::align::Alignment;
use flaccy_library::music_video::{Candidate, TimeMap};

use super::*;
use crate::tests::TestDir;

/// A YouTube with one video that counts what it is asked for; `slow` keeps a fetch going until nobody wants it.
#[derive(Default)]
struct Tube {
    searches: AtomicUsize,
    fetches: AtomicUsize,
    given_up: AtomicUsize,
    slow: bool,
    blocked: bool,
}

impl VideoSource for Tube {
    fn search(&self, title: &str, _artist: &str) -> SearchOutcome {
        self.searches.fetch_add(1, Ordering::SeqCst);
        if self.blocked {
            return SearchOutcome::Failed("YouTube blocked the request".into());
        }
        let found = Candidate { title: format!("Band - {title} (Official Video)"), channel: "Band".into(), duration: 200.0, ..Candidate::bare("searched_01") };
        SearchOutcome::Found(vec![found])
    }

    fn fetch(&self, _video_id: &str, file: &Path, unwanted: &dyn Fn() -> bool) -> Result<(), String> {
        self.fetches.fetch_add(1, Ordering::SeqCst);
        while self.slow {
            if unwanted() {
                self.given_up.fetch_add(1, Ordering::SeqCst);
                return Err(UNWANTED.to_owned());
            }
            std::thread::sleep(Duration::from_millis(20));
        }
        std::fs::write(file, b"video").map_err(|error| error.to_string())
    }

    fn align(&self, _video_id: &str, _song: &Path, _scratch: &Path) -> Option<Option<Alignment>> {
        Some(Some(Alignment { map: TimeMap::single(3.0), confidence: 1.0 }))
    }
}

/// Videos that stop with the test, so a slow fetch never outlives it.
struct Stopping(Arc<Videos>);

impl std::ops::Deref for Stopping {
    type Target = Arc<Videos>;

    fn deref(&self) -> &Arc<Videos> {
        &self.0
    }
}

impl Drop for Stopping {
    fn drop(&mut self) {
        self.0.stop();
    }
}

async fn eventually(what: &str, is_so: impl Fn() -> bool) {
    for _ in 0..600 {
        if is_so() {
            return;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("never happened: {what}");
}

fn videos(dir: &TestDir, tube: &Arc<Tube>) -> Stopping {
    let source: Arc<dyn VideoSource> = tube.clone();
    Stopping(Arc::new(Videos {
        source: Some(source),
        folder: dir.path().join("videos"),
        database: dir.path().join("server.sqlite"),
        beside: Some(dir.path().join("flaccy.sqlite")),
        jobs: Mutex::default(),
        lanes: Arc::new(Semaphore::new(LANES)),
        resting: Mutex::default(),
        is_stopping: Arc::default(),
    }))
}

fn song(title: &str) -> Song {
    Song { title: title.into(), artist: "Band".into(), seconds: 200.0, file: PathBuf::from("/nowhere.flac") }
}

async fn settled(videos: &Arc<Videos>, title: &str) -> Stage {
    let ask = videos.ask(song(title), false);
    let (mut revision, mut stage) = ask.after(None, Duration::from_secs(5)).await;
    while !stage.is_final() {
        (revision, stage) = ask.after(Some(revision), Duration::from_secs(5)).await;
    }
    stage
}

fn picked_by_hand() -> VideoMatch {
    let mut found = choose::build_match(&Candidate::bare("byhandhand1"), "");
    found.chosen_by_user = true;
    found.trim = 0.25;
    found
}

#[tokio::test]
async fn what_flaccy_on_this_computer_picked_comes_before_any_search() {
    let (dir, tube) = (TestDir::new(), Arc::new(Tube::default()));
    let theirs = Db::open(&dir.path().join("flaccy.sqlite")).unwrap();
    theirs.save_music_video("Song", "Band", Some(&picked_by_hand()), 1.0, MATCH_VERSION);
    theirs.set_music_video_hidden("Hidden", "Band", true);
    let videos = videos(&dir, &tube);
    for _ in 0..2 {
        let Stage::Ready { found, settled: true } = settled(&videos, "Song").await else { panic!("no video") };
        assert_eq!(found.video_id, "byhandhand1");
        assert_eq!(found.video_time(10.0), 13.25, "the server's own alignment, with the listener's correction on top");
    }
    assert!(matches!(settled(&videos, "Hidden").await, Stage::Missing(_)));
    assert_eq!(tube.searches.load(Ordering::SeqCst), 0);
    assert_eq!(tube.fetches.load(Ordering::SeqCst), 1);
    assert!(!theirs.fetch_music_video("Song", "Band").unwrap().aligned, "the other program's library is left as it was");
}

#[tokio::test]
async fn a_fetch_nobody_waits_for_is_given_up_and_can_be_asked_for_again() {
    let (dir, tube) = (TestDir::new(), Arc::new(Tube { slow: true, ..Tube::default() }));
    let videos = videos(&dir, &tube);
    let first = videos.ask(song("Song"), true);
    drop(first);
    eventually("the first fetch", || tube.fetches.load(Ordering::SeqCst) == 1).await;
    assert_eq!(tube.given_up.load(Ordering::SeqCst), 0, "the next song is fetched with nobody waiting");
    drop(videos.ask(song("Other"), true));
    eventually("only the newest next song is kept going", || videos.jobs().len() == 1).await;
    assert_eq!(tube.given_up.load(Ordering::SeqCst), 1);
    drop(videos.ask(song("Song"), false));
    assert_eq!(videos.jobs().len(), 2);
}

#[tokio::test]
async fn youtube_is_left_alone_once_it_turns_this_computer_away() {
    let (dir, tube) = (TestDir::new(), Arc::new(Tube { blocked: true, ..Tube::default() }));
    let videos = videos(&dir, &tube);
    for title in ["Song", "Song", "Other"] {
        assert!(matches!(settled(&videos, title).await, Stage::Failed(_)));
    }
    assert_eq!(tube.searches.load(Ordering::SeqCst), 1);
}

#[test]
fn only_the_id_of_a_video_names_a_file() {
    let (dir, tube) = (TestDir::new(), Arc::new(Tube::default()));
    let videos = videos(&dir, &tube);
    assert!(videos.path("dQw4w9WgXcQ").is_some());
    for wrong in ["", "../../../etc", "dQw4w9WgXc/", "dQw4w9WgXcQQ", "dQw4w9WgXc\u{e9}"] {
        assert!(videos.path(wrong).is_none(), "{wrong}");
    }
}
