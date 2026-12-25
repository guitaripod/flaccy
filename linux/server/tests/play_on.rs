//! Play On end to end on the Linux client's own code: two computers of one person, each with its own library, the real live
//! channel client and the Play On engine on its thread, through this server. One computer moves its music to the other, then
//! controls it, with the latency of each step held to a bound.

mod common;

use std::sync::mpsc::{self, Receiver};
use std::sync::Arc;
use std::time::{Duration, Instant};

use common::http::{Device, Harness};
use common::TempDir;
use flaccy_library::db::{Db, NewTrack};
use flaccy_library::play_on::{worker, Effect, Input, Local, Output, PlayOnHandle, View};
use flaccy_library::server_sync::live::{Live, LiveEvent};
use flaccy_server::security::Role;
use flaccy_shared::play_on::{Command, Kind, Repeat, State};

/// The server takes five commands a device in this long, so the controls start once the move's own frames have left that
/// window and each one is timed on its own.
const RATE_WINDOW: Duration = Duration::from_millis(1_100);

const TITLES: [&str; 4] = ["Glass Tide", "Low Orbit", "Night Ferry", "Copper Sky"];

struct Computer {
    handle: PlayOnHandle,
    outputs: Receiver<Output>,
    _live: Live,
    _folder: TempDir,
    library: Db,
    view: View,
}

fn library_at(folder: &std::path::Path) -> std::path::PathBuf {
    let path = folder.join("library.sqlite");
    let db = Db::open(&path).expect("database");
    for (number, title) in TITLES.iter().enumerate() {
        let track = NewTrack {
            rel_path: format!("Meridian Wolde/Parallax Hours/0{} {title}.flac", number + 1),
            title: (*title).to_owned(),
            artist: "Meridian Wolde".to_owned(),
            album: "Parallax Hours".to_owned(),
            album_artist: None,
            track_number: number as i32 + 1,
            duration: 240.0,
            codec: Some("FLAC".to_owned()),
            bit_depth: Some(24),
            sample_rate: Some(96_000),
            channels: Some(2),
            artwork: None,
            signature: None,
            fingerprint: None,
            tagged: Default::default(),
        };
        db.insert_track(&track).expect("insert");
    }
    path
}

fn start(harness: &Harness, device: &Device, name: &str) -> Computer {
    let folder = TempDir::new("play-on");
    let path = library_at(folder.path());
    let (sink, outputs) = mpsc::channel();
    let handle = worker::spawn(path.clone(), Kind::Linux, move |output| {
        let _ = sink.send(output);
    })
    .expect("the engine's thread");
    handle.send(Input::Enrolled { me: device.id.clone(), name: name.to_owned() });
    let events = handle.clone();
    let live = Live::start_with(&format!("http://{}", harness.address), &device.token, None, handle.outbox(), move |event| {
        let input = match event {
            LiveEvent::Up => Input::Opened,
            LiveEvent::Down | LiveEvent::Revoked => Input::Closed,
            LiveEvent::Frame(text) => Input::Frame(text),
            LiveEvent::Poke { .. } | LiveEvent::Waiting(_) => return,
        };
        events.send(input);
    })
    .expect("the live channel");
    Computer { handle, outputs, _live: live, _folder: folder, library: Db::open(&path).expect("database"), view: View::default() }
}

impl Computer {
    /// Reads outputs until one satisfies `wanted`, keeping the latest view.
    fn until(&mut self, within: Duration, mut wanted: impl FnMut(&Output, &View) -> bool) -> Option<Output> {
        let deadline = Instant::now() + within;
        while let Some(left) = deadline.checked_duration_since(Instant::now()) {
            let Ok(output) = self.outputs.recv_timeout(left) else { break };
            if let Output::View(view) = &output {
                self.view = view.as_ref().clone();
            }
            if wanted(&output, &self.view) {
                return Some(output);
            }
        }
        None
    }

    fn playing(&self, index: usize, position_ms: i64, queue_id: &str) -> Local {
        Local {
            state: State::Playing,
            queue: Arc::new(self.library.fetch_all_tracks()),
            queue_id: queue_id.to_owned(),
            rev: 0,
            index,
            position_ms,
            duration_ms: 240_000,
            shuffle: false,
            repeat: Repeat::Off,
            volume: Some(0.7),
            sleep: None,
            context: None,
            format: Some("FLAC · 24/96".to_owned()),
        }
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn music_moves_between_two_computers_and_every_control_arrives_at_once() {
    let harness = Harness::start().await;
    let studio_device = harness.enroll("alice", Role::Member).await;
    let kitchen_device = harness.enroll("alice", Role::Member).await;
    let mut studio = start(&harness, &studio_device, "Studio");
    let mut kitchen = start(&harness, &kitchen_device, "Kitchen");
    let kitchen_id = kitchen_device.id.clone();

    let both_online = |output: &Output, view: &View| matches!(output, Output::View(_)) && view.available;
    assert!(studio.until(Duration::from_secs(5), both_online).is_some(), "the studio's channel opens");
    assert!(kitchen.until(Duration::from_secs(5), both_online).is_some(), "the kitchen's channel opens");

    studio.handle.send(Input::Local(studio.playing(1, 42_000, "studio-queue")));
    let seen = kitchen.until(Duration::from_secs(3), |_, view| {
        view.devices.iter().any(|device| device.name == "Studio" && device.state == State::Playing)
    });
    assert!(seen.is_some(), "the kitchen sees the studio playing, by its name");
    let listed = kitchen.view.devices.iter().find(|device| device.name == "Studio").expect("listed");
    assert_eq!(listed.song.as_ref().map(|song| song.title.as_str()), Some("Low Orbit"));
    assert!(studio.until(Duration::from_secs(3), |_, view| view.devices.iter().any(|device| device.id == kitchen_id)).is_some());

    let asked = Instant::now();
    studio.handle.send(Input::Choose(Some(kitchen_id.clone())));
    let adoption = kitchen.until(Duration::from_secs(5), |output, _| matches!(output, Output::Effect(Effect::Adopt(_))));
    let Some(Output::Effect(Effect::Adopt(adoption))) = adoption else { panic!("the kitchen is asked to take the music") };
    let landed = asked.elapsed();
    let titles: Vec<&str> = adoption.tracks.iter().map(|track| track.title.as_str()).collect();
    assert_eq!(titles, TITLES.to_vec());
    assert_eq!(adoption.index, 1);
    assert!((42_000..44_000).contains(&adoption.position_ms), "picks up at {} ms", adoption.position_ms);
    assert!(adoption.play);
    kitchen.handle.send(Input::Adopted { transfer: adoption.transfer.clone(), result: Ok("kitchen-queue".to_owned()) });
    kitchen.handle.send(Input::Local(kitchen.playing(1, adoption.position_ms, "kitchen-queue")));
    let paused = studio.until(Duration::from_secs(5), |output, _| matches!(output, Output::Effect(Effect::PauseHere)));
    assert!(paused.is_some(), "the studio stops once the kitchen took the music");
    let controls = studio.until(Duration::from_secs(5), |_, view| view.target.as_deref() == Some(kitchen_id.as_str()));
    assert!(controls.is_some(), "the studio now controls the kitchen");
    let moved = asked.elapsed();
    std::thread::sleep(RATE_WINDOW);

    let mut slowest = Duration::ZERO;
    for command in [Command::Pause, Command::Play, Command::Next, Command::Seek { ms: 90_000 }, Command::Volume { value: 0.3 }] {
        let sent = Instant::now();
        studio.handle.send(Input::Ask(command.clone()));
        let heard = kitchen.until(Duration::from_secs(3), |output, _| {
            matches!(output, Output::Effect(Effect::Obey(obeyed)) if *obeyed == command)
        });
        assert!(heard.is_some(), "the kitchen obeys {}", command.name());
        slowest = slowest.max(sent.elapsed());
        std::thread::sleep(Duration::from_millis(300));
    }
    println!("Play On over the server: kitchen asked to take the music in {landed:?}, move settled in {moved:?}, slowest control {slowest:?}");
    assert!(landed < Duration::from_millis(500), "the move reached the kitchen in {landed:?}");
    assert!(slowest < Duration::from_millis(150), "the slowest control took {slowest:?}");
    drop(studio);
    drop(kitchen);
    harness.stop().await;
}
